// Tolerant parser/normalizer for user-supplied 3DS keys files
// (legacy aes_keys.txt and current Azahar keys.txt).
//
// The Azahar core skips lines it cannot parse instead of rejecting
// the whole file, and current keys.txt files use section headers
// (":AES", ":RSA", ...). Real-world files also arrive with a BOM,
// CRLF, UTF-16 encoding, spaces around '=', inline comments, quoted
// or 0x-prefixed values. The previous validator rejected all of
// those, including perfectly valid sectioned keys.txt files.
//
// This header is plain C so it can be unit-tested off-device
// (tests/test_aes_keys.c). It never logs key material.
//
// MKParseKeysFile returns the number of AES entries found, or -1
// when there are none. When outNormalized is non-NULL it receives a
// malloc'd canonical copy (caller frees): UTF-8, LF, ":AES" section
// header inserted before plain entries (the core only reads AES
// entries under that header), names/values trimmed, hex lowercased.
// Non-AES sections are preserved verbatim (trimmed name=value).
#ifndef MK_KEYS_PARSER_H
#define MK_KEYS_PARSER_H

#include <ctype.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

static inline int MKKeysIsSpace(unsigned char c) {
    return c == ' ' || c == '\t' || c == '\r' || c == '\f' || c == '\v';
}

// Decode input to a malloc'd UTF-8-ish byte string. Handles UTF-8
// BOM and UTF-16LE/BE (with or without BOM heuristics via NULs).
// Non-ASCII bytes are kept; they only invalidate their own line.
static inline char *MKKeysDecode(const unsigned char *data, size_t len,
                                 size_t *outLen) {
    int utf16 = 0; // 1 = LE, 2 = BE
    size_t start = 0;
    if (len >= 2 && data[0] == 0xFF && data[1] == 0xFE) {
        utf16 = 1; start = 2;
    } else if (len >= 2 && data[0] == 0xFE && data[1] == 0xFF) {
        utf16 = 2; start = 2;
    } else if (len >= 4 && data[1] == 0 && data[3] == 0 &&
               data[0] != 0 && data[2] != 0) {
        utf16 = 1;
    } else if (len >= 4 && data[0] == 0 && data[2] == 0 &&
               data[1] != 0 && data[3] != 0) {
        utf16 = 2;
    }
    char *out = (char *)malloc(len + 1);
    if (!out) return NULL;
    size_t o = 0;
    if (utf16) {
        for (size_t i = start; i + 1 < len; i += 2) {
            unsigned unit = utf16 == 1
                ? (unsigned)(data[i] | (data[i + 1] << 8))
                : (unsigned)((data[i] << 8) | data[i + 1]);
            out[o++] = unit < 0x80 ? (char)unit : '?';
        }
    } else {
        if (len >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF)
            start = 3;
        for (size_t i = start; i < len; i++) {
            if (data[i] != 0) out[o++] = (char)data[i];
        }
    }
    out[o] = '\0';
    if (outLen) *outLen = o;
    return out;
}

struct MKKeysBuf {
    char *data;
    size_t len, cap;
};

static inline int MKKeysBufAppend(struct MKKeysBuf *b, const char *s,
                                  size_t n) {
    if (b->len + n + 1 > b->cap) {
        size_t cap = b->cap ? b->cap : 1024;
        while (cap < b->len + n + 1) cap *= 2;
        char *grown = (char *)realloc(b->data, cap);
        if (!grown) return 0;
        b->data = grown;
        b->cap = cap;
    }
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
    return 1;
}

static inline int MKKeysNameValid(const char *s, size_t n) {
    if (n == 0) return 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (!isalnum(c) && c != '_' && c != '-' && c != '.') return 0;
    }
    return 1;
}

static inline int MKParseKeysFile(const unsigned char *data, size_t len,
                                  char **outNormalized) {
    if (outNormalized) *outNormalized = NULL;
    if (!data || len == 0) return -1;
    size_t textLen = 0;
    char *text = MKKeysDecode(data, len, &textLen);
    if (!text) return -1;

    struct MKKeysBuf out = {0};
    int aesCount = 0;
    int inAES = 1;       // plain legacy files have no header
    int wroteHeader = 0; // a section header for current section emitted
    int ok = 1;

    size_t pos = 0;
    while (pos <= textLen && ok) {
        size_t lineEnd = pos;
        while (lineEnd < textLen && text[lineEnd] != '\n') lineEnd++;
        char *line = text + pos;
        size_t n = lineEnd - pos;
        pos = lineEnd + 1;
        if (lineEnd == textLen && n == 0) break;

        // Trim, including full-width spaces (E3 80 80).
        while (n > 0 && MKKeysIsSpace((unsigned char)line[0])) { line++; n--; }
        while (n >= 3 && memcmp(line, "\xE3\x80\x80", 3) == 0) { line += 3; n -= 3; }
        while (n > 0 && MKKeysIsSpace((unsigned char)line[n - 1])) n--;
        while (n >= 3 && memcmp(line + n - 3, "\xE3\x80\x80", 3) == 0) n -= 3;
        if (n == 0 || line[0] == '#' || line[0] == ';') continue;

        // Section header ":AES" / ":RSA" ...
        if (line[0] == ':') {
            size_t s = 1;
            while (s < n && MKKeysIsSpace((unsigned char)line[s])) s++;
            size_t e = s;
            while (e < n && !MKKeysIsSpace((unsigned char)line[e]) &&
                   line[e] != '#' && line[e] != ';') e++;
            inAES = (e - s == 3 && memcmp(line + s, "AES", 3) == 0);
            wroteHeader = 0;
            if (e > s) {
                ok = MKKeysBufAppend(&out, ":", 1) &&
                     MKKeysBufAppend(&out, line + s, e - s) &&
                     MKKeysBufAppend(&out, "\n", 1);
                wroteHeader = 1;
            }
            continue;
        }

        // Find '=' (also full-width ＝, EF BC 9D).
        size_t eq = (size_t)-1, eqLen = 1;
        for (size_t i = 0; i < n; i++) {
            if (line[i] == '=') { eq = i; break; }
            if (i + 2 < n && memcmp(line + i, "\xEF\xBC\x9D", 3) == 0) {
                eq = i; eqLen = 3; break;
            }
        }
        if (eq == (size_t)-1) continue; // core skips unparseable lines

        size_t nameEnd = eq;
        while (nameEnd > 0 && MKKeysIsSpace((unsigned char)line[nameEnd - 1]))
            nameEnd--;
        if (!MKKeysNameValid(line, nameEnd)) continue;

        char *value = line + eq + eqLen;
        size_t vn = n - (eq + eqLen);
        // Strip inline comment.
        for (size_t i = 0; i < vn; i++) {
            if (value[i] == '#' || value[i] == ';') { vn = i; break; }
        }
        while (vn > 0 && MKKeysIsSpace((unsigned char)value[0])) { value++; vn--; }
        while (vn > 0 && MKKeysIsSpace((unsigned char)value[vn - 1])) vn--;
        if (vn >= 2 && ((value[0] == '"' && value[vn - 1] == '"') ||
                        (value[0] == '\'' && value[vn - 1] == '\''))) {
            value++; vn -= 2;
        }
        if (vn == 0) continue;

        if (!inAES) {
            // Preserve other sections (e.g. RSA) as trimmed name=value.
            if (!wroteHeader) continue;
            ok = MKKeysBufAppend(&out, line, nameEnd) &&
                 MKKeysBufAppend(&out, "=", 1) &&
                 MKKeysBufAppend(&out, value, vn) &&
                 MKKeysBufAppend(&out, "\n", 1);
            continue;
        }

        // AES value: optional 0x, internal spaces/underscores ignored.
        char hex[8192];
        size_t hn = 0;
        size_t vi = 0;
        if (vn > 2 && value[0] == '0' && (value[1] == 'x' || value[1] == 'X'))
            vi = 2;
        int valid = 1;
        for (; vi < vn; vi++) {
            unsigned char c = (unsigned char)value[vi];
            if (MKKeysIsSpace(c) || c == '_') continue;
            if (!isxdigit(c) || hn >= sizeof(hex) - 1) { valid = 0; break; }
            hex[hn++] = (char)tolower(c);
        }
        if (!valid || hn == 0 || (hn % 2) != 0) continue;

        if (!wroteHeader) {
            ok = MKKeysBufAppend(&out, ":AES\n", 5);
            wroteHeader = 1;
            if (!ok) break;
        }
        ok = MKKeysBufAppend(&out, line, nameEnd) &&
             MKKeysBufAppend(&out, "=", 1) &&
             MKKeysBufAppend(&out, hex, hn) &&
             MKKeysBufAppend(&out, "\n", 1);
        if (ok) aesCount++;
    }

    free(text);
    if (!ok || aesCount == 0) {
        free(out.data);
        return -1;
    }
    if (outNormalized) *outNormalized = out.data;
    else free(out.data);
    return aesCount;
}

#endif // MK_KEYS_PARSER_H
