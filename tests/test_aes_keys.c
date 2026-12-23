// Off-device tests for Mikan/MKKeysParser.h.
// Build: cc -std=c11 -Wall -Wextra -o /tmp/test_aes_keys tests/test_aes_keys.c
#include "../Mikan/MKKeysParser.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static int parse(const char *s, char **out) {
    return MKParseKeysFile((const unsigned char *)s, strlen(s), out);
}

int main(void) {
    char *out = NULL;

    // Plain legacy aes_keys.txt.
    assert(parse("slot0x25KeyX=00112233445566778899aabbccddeeff\n"
                 "slot0x18KeyX=FFEEDDCCBBAA99887766554433221100\n", &out) == 2);
    assert(strstr(out, ":AES\nslot0x25KeyX=0011") == out);
    assert(strstr(out, "ffeeddcc") != NULL); // lowercased
    free(out); out = NULL;

    // Current Azahar keys.txt with section headers (the reported bug:
    // ":AES" has no '=' and the old validator rejected the file).
    assert(parse(":AES\nslot0x25KeyX=00112233445566778899aabbccddeeff\n"
                 ":RSA\nesRootMod=abcd=ef01\n", &out) == 1);
    assert(strstr(out, ":RSA\nesRootMod=abcd=ef01\n") != NULL);
    free(out); out = NULL;

    // BOM + CRLF + comments + spaces + inline comment + quotes + 0x.
    assert(parse("\xEF\xBB\xBF# comment\r\n"
                 "  slot0x25KeyX = \"0x00112233445566778899AABBCCDDEEFF\" ; note\r\n"
                 "\r\n; another\r\n"
                 "generatorConstant=0011 2233 4455 6677 8899 aabb ccdd eeff # x\n",
                 &out) == 2);
    free(out); out = NULL;

    // UTF-16LE with BOM.
    const char *plain = ":AES\nslot0x25KeyX=00112233445566778899aabbccddeeff\n";
    unsigned char u16[256];
    size_t un = 0;
    u16[un++] = 0xFF; u16[un++] = 0xFE;
    for (const char *p = plain; *p; p++) { u16[un++] = (unsigned char)*p; u16[un++] = 0; }
    assert(MKParseKeysFile(u16, un, &out) == 1);
    free(out); out = NULL;

    // Full-width equals and space (Japanese IME accidents).
    assert(parse("slot0x25KeyX\xEF\xBC\x9D"
                 "00112233445566778899aabbccddeeff\n", &out) == 1);
    free(out); out = NULL;

    // Garbage lines are skipped like the core does; valid keys survive.
    assert(parse("not a key line\nslot0x25KeyX=zz\n"
                 "slot0x18KeyX=00112233445566778899aabbccddeeff\n", &out) == 1);
    free(out); out = NULL;

    // No valid AES entries at all -> invalid.
    assert(parse("", &out) == -1 && out == NULL);
    assert(parse("# only comments\n", &out) == -1);
    assert(parse(":RSA\nesRootMod=abcd\n", &out) == -1);
    assert(parse("slot0x25KeyX=xyz\n", &out) == -1);
    assert(parse("slot0x25KeyX=001\n", &out) == -1); // odd hex length

    // Missing-entry report for encrypted-CIA installs.
    const char *hex32 = "00112233445566778899aabbccddeeff";
    char full[4096];
    snprintf(full, sizeof(full),
             ":AES\ngeneratorConstant=%s\nslot0x3DKeyX=%s\ncommon0=%s\n"
             "slot0x2CKeyX=%s\nslot0x25KeyX=%s\nslot0x18KeyX=%s\n"
             "slot0x1BKeyX=%s\n:RSA\nesRootExp=010001\nesRootMod=%s\n"
             "accessDescExp=010001\naccessDescMod=%s\n"
             "ncchCfaExp=010001\nncchCfaMod=%s\n",
             hex32, hex32, hex32, hex32, hex32, hex32, hex32, hex32, hex32,
             hex32);
    assert(MKKeysMissingInstallEntries((const unsigned char *)full,
                                       strlen(full)) == 0);
    // Legacy plain file: common2 counts, RSA section absent, short
    // values and values containing '=' do not count (core rules).
    const char *partial =
        "generatorConstant=0011\n"
        "common2=00112233445566778899aabbccddeeff\n"
        ":RSA\nesRootMod=abcd=ef01\n";
    unsigned missing = MKKeysMissingInstallEntries(
        (const unsigned char *)partial, strlen(partial));
    assert(missing & MKKeysMissingGeneratorConstant); // too short
    assert(!(missing & MKKeysMissingCommonKey));
    assert(missing & MKKeysMissingSlot0x3DKeyX);
    assert(missing & MKKeysMissingEsRootMod); // '=' in value: core skips
    assert((missing & MKKeysMissingTitleKeyMask) ==
           (MKKeysMissingGeneratorConstant | MKKeysMissingSlot0x3DKeyX));
    // No parseable keys at all: everything missing.
    assert(MKKeysMissingInstallEntries((const unsigned char *)"junk", 4) ==
           MKKeysMissingAll);

    printf("test_aes_keys: all passed\n");
    return 0;
}
