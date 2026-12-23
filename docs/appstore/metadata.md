# App Store metadata drafts (11 languages)

Status: draft for App Store Connect entry. Do not submit until the
checklist in `README.md` is cleared (bundled-system list re-verified
against the signed build, homebrew demo decision, URLs live).

Rules applied (see research report 2026-12-17, guidelines 2.3.7/5.2):
- Name is the original brand only. No console/game trademarks in the
  name, subtitle, or keywords.
- Console names appear only in the description body as a factual
  compatibility list, with a not-affiliated disclaimer.
- No claim of game downloads, ROM/BIOS/key availability, or full-speed
  performance. Experimental systems are labelled experimental.
- Plain factual copy; no superlatives or unverifiable claims.
- Core/project names (Azahar, mGBA, PPSSPP, Delta, Pretendo, ...)
  likewise stay out of name/subtitle/keywords/promotional text;
  they may appear only in the description body as factual
  compatibility/attribution statements, never as branding.
- Re-audited 2026-12-23: name/subtitle/keywords/promotional text in
  all 11 locales contain no console, company, core, or other-app
  trademark terms. Console names appear only in the description
  compatibility list, each locale ends with the not-affiliated
  disclaimer, and each description now carries the GPL
  corresponding-source URL.

Field limits validated by script (description counts below predate
the 2026-12-23 source-URL line; re-validate at entry): name/subtitle <= 30 characters,
promotional text <= 170 characters, description <= 4000 characters,
keywords <= 100 bytes UTF-8.

Common to all locales:
- Name: `Mikan`
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/
- Category (proposed): Entertainment (primary), no secondary.
  Folium/Manic precedent; PPSSPP uses Games. Final choice is the
  account holder's.
- Price: Free, no in-app purchases (no StoreKit code in the app).


## ja — Japanese

- Name (5 chars): Mikan
- Subtitle (13 chars): マルチシステムエミュレータ
- Promotional text (51 chars): JITなしで動作するマルチシステムエミュレータ。自分のゲームファイルを読み込んで遊べます。全機能無料。
- Keywords (84 bytes): エミュレータ,レトロ,ゲーム,セーブ,チート,対戦,コントローラ
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (625 chars):

```
MikanはiPhoneとiPad向けのマルチシステムゲームエミュレータです。「ファイル」や自分のストレージから読み込んだゲームファイルを実行します。ゲーム、BIOS、暗号鍵は含まれておらず、アプリからゲームをダウンロードすることもできません。

対応機種: Nintendo 3DS、Nintendo DS、Game Boy、Game Boy Color、Game Boy Advance、NES、SNES、Nintendo 64、PlayStation、PlayStation Portable。GameCube、Wii、Wii U、PlayStation 2は実験的対応で、実速度で動作しない場合があります。

主な機能: ライブラリ、ステートセーブ、自分で入力・読み込みするチート、巻き戻し、速度変更、機種別タッチレイアウト、外部コントローラーとキーボード、対応機種でのローカル／オンライン対戦、セーブと設定のiCloud同期、外部ディスプレイ出力、スクリーンショットと動画録画。

Mikanはインタプリタのみで動作し、JITコンパイルは使用しません。そのため性能はゲームと端末によって異なります。自分が合法的に所有し、自分でダンプしたゲームファイルとシステムファイルのみを使用してください。

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikanは任天堂、ソニー・インタラクティブエンタテインメント、その他のゲーム機メーカーとは関係ありません。すべての商標は各所有者に帰属します。
```


## en — English (U.S.)

- Name (5 chars): Mikan
- Subtitle (21 chars): Multi-system emulator
- Promotional text (96 chars): A multi-system emulator with no JIT. Import your own game files and play. Every feature is free.
- Keywords (75 bytes): emulator,retro,games,save states,cheats,netplay,controller,library,handheld
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (1124 chars):

```
Mikan is a multi-system game emulator for iPhone and iPad. It runs game files that you import from Files or your own storage. No games, BIOS files, or encryption keys are included, and the app does not download games.

Supported systems: Nintendo 3DS, Nintendo DS, Game Boy, Game Boy Color, Game Boy Advance, NES, SNES, Nintendo 64, PlayStation, and PlayStation Portable. GameCube, Wii, Wii U, and PlayStation 2 support is experimental and may not run at full speed.

Features: library, save states, cheats you enter or import, rewind, speed control, per-system touch layouts, external controllers and keyboards, local and online multiplayer where the emulated system supports it, iCloud sync of saves and settings, external display output, and screenshots and video recording.

Mikan uses interpreters only and does not use JIT compilation, so performance varies by game and device. Use only game files and system files that you legally own and have dumped yourself.

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan is not affiliated with Nintendo, Sony Interactive Entertainment, or any other console manufacturer. All trademarks belong to their respective owners.
```


## zh-Hans — Chinese (Simplified)

- Name (5 chars): Mikan
- Subtitle (6 chars): 多系统模拟器
- Promotional text (37 chars): 不使用 JIT 的多系统模拟器。导入自己的游戏文件即可游玩。全部功能免费。
- Keywords (70 bytes): 模拟器,复古,游戏,即时存档,金手指,联机,手柄,游戏库
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (482 chars):

```
Mikan 是一款适用于 iPhone 和 iPad 的多系统游戏模拟器。它运行你从「文件」或自己的存储中导入的游戏文件。应用不包含游戏、BIOS 文件或加密密钥，也不能下载游戏。

支持的系统：Nintendo 3DS、Nintendo DS、Game Boy、Game Boy Color、Game Boy Advance、NES、SNES、Nintendo 64、PlayStation 和 PlayStation Portable。GameCube、Wii、Wii U 和 PlayStation 2 为实验性支持，可能无法全速运行。

功能：游戏库、即时存档、自行输入或导入的金手指、倒带、速度调节、按系统划分的触控布局、外接手柄和键盘、所模拟系统支持时的本地与在线多人游戏、存档与设置的 iCloud 同步、外接显示输出、截图和录像。

Mikan 仅使用解释器，不使用 JIT 编译，因此性能因游戏和设备而异。请仅使用你合法拥有并自行转储的游戏文件和系统文件。

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan 与任天堂、索尼互动娱乐或其他任何主机厂商无关。所有商标归其各自所有者所有。
```


## zh-Hant — Chinese (Traditional)

- Name (5 chars): Mikan
- Subtitle (6 chars): 多系統模擬器
- Promotional text (37 chars): 不使用 JIT 的多系統模擬器。匯入自己的遊戲檔案即可遊玩。全部功能免費。
- Keywords (73 bytes): 模擬器,復古,遊戲,即時存檔,金手指,連線,控制器,遊戲庫
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (486 chars):

```
Mikan 是一款適用於 iPhone 和 iPad 的多系統遊戲模擬器。它執行你從「檔案」或自己的儲存空間匯入的遊戲檔案。App 不包含遊戲、BIOS 檔案或加密金鑰，也不能下載遊戲。

支援的系統：Nintendo 3DS、Nintendo DS、Game Boy、Game Boy Color、Game Boy Advance、NES、SNES、Nintendo 64、PlayStation 和 PlayStation Portable。GameCube、Wii、Wii U 和 PlayStation 2 為實驗性支援，可能無法全速執行。

功能：遊戲庫、即時存檔、自行輸入或匯入的金手指、倒轉、速度調節、依系統劃分的觸控佈局、外接控制器和鍵盤、所模擬系統支援時的本機與線上多人遊戲、存檔與設定的 iCloud 同步、外接顯示輸出、截圖和錄影。

Mikan 僅使用直譯器，不使用 JIT 編譯，因此效能因遊戲和裝置而異。請僅使用你合法擁有並自行轉儲的遊戲檔案和系統檔案。

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan 與任天堂、索尼互動娛樂或其他任何主機廠商無關。所有商標歸其各自所有者所有。
```


## ko — Korean

- Name (5 chars): Mikan
- Subtitle (12 chars): 멀티 시스템 에뮬레이터
- Promotional text (59 chars): JIT를 사용하지 않는 멀티 시스템 에뮬레이터. 자신의 게임 파일을 가져와 플레이하세요. 모든 기능 무료.
- Keywords (75 bytes): 에뮬레이터,레트로,게임,세이브,치트,넷플레이,컨트롤러
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (696 chars):

```
Mikan은 iPhone과 iPad용 멀티 시스템 게임 에뮬레이터입니다. '파일'이나 자신의 저장소에서 가져온 게임 파일을 실행합니다. 게임, BIOS 파일, 암호화 키는 포함되어 있지 않으며 앱에서 게임을 다운로드할 수도 없습니다.

지원 시스템: Nintendo 3DS, Nintendo DS, Game Boy, Game Boy Color, Game Boy Advance, NES, SNES, Nintendo 64, PlayStation, PlayStation Portable. GameCube, Wii, Wii U, PlayStation 2는 실험적 지원으로 전체 속도로 실행되지 않을 수 있습니다.

기능: 라이브러리, 세이브 스테이트, 직접 입력하거나 가져오는 치트, 되감기, 속도 조절, 시스템별 터치 레이아웃, 외장 컨트롤러와 키보드, 에뮬레이션 시스템이 지원하는 경우 로컬 및 온라인 멀티플레이, 세이브와 설정의 iCloud 동기화, 외부 디스플레이 출력, 스크린샷과 동영상 녹화.

Mikan은 인터프리터만 사용하고 JIT 컴파일을 사용하지 않으므로 성능은 게임과 기기에 따라 다릅니다. 합법적으로 소유하고 직접 덤프한 게임 파일과 시스템 파일만 사용하세요.

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan은 Nintendo, Sony Interactive Entertainment 또는 기타 콘솔 제조사와 관련이 없습니다. 모든 상표는 각 소유자에게 귀속됩니다.
```


## es — Spanish

- Name (5 chars): Mikan
- Subtitle (21 chars): Emulador multisistema
- Promotional text (93 chars): Emulador multisistema sin JIT. Importa tus propios archivos de juego y juega. Todo es gratis.
- Keywords (70 bytes): emulador,retro,juegos,guardado rápido,trucos,netplay,mando,biblioteca
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (1218 chars):

```
Mikan es un emulador de juegos multisistema para iPhone y iPad. Ejecuta archivos de juego que importas desde Archivos o tu propio almacenamiento. No incluye juegos, archivos BIOS ni claves de cifrado, y la app no descarga juegos.

Sistemas compatibles: Nintendo 3DS, Nintendo DS, Game Boy, Game Boy Color, Game Boy Advance, NES, SNES, Nintendo 64, PlayStation y PlayStation Portable. La compatibilidad con GameCube, Wii, Wii U y PlayStation 2 es experimental y puede no alcanzar la velocidad completa.

Funciones: biblioteca, guardado rápido, trucos que introduces o importas, rebobinado, control de velocidad, diseños táctiles por sistema, mandos y teclados externos, multijugador local y en línea cuando el sistema emulado lo permite, sincronización de partidas y ajustes con iCloud, salida a pantalla externa, capturas y grabación de vídeo.

Mikan usa solo intérpretes y no usa compilación JIT, por lo que el rendimiento varía según el juego y el dispositivo. Usa solo archivos de juego y de sistema que poseas legalmente y hayas volcado tú mismo.

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan no está afiliado a Nintendo, Sony Interactive Entertainment ni a ningún otro fabricante de consolas. Todas las marcas pertenecen a sus respectivos propietarios.
```


## fr — French

- Name (5 chars): Mikan
- Subtitle (22 chars): Émulateur multisystème
- Promotional text (97 chars): Émulateur multisystème sans JIT. Importez vos propres fichiers de jeu et jouez. Tout est gratuit.
- Keywords (78 bytes): émulateur,rétro,jeux,sauvegarde rapide,astuces,netplay,manette,bibliothèque
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (1292 chars):

```
Mikan est un émulateur de jeux multisystème pour iPhone et iPad. Il exécute les fichiers de jeu que vous importez depuis Fichiers ou votre propre stockage. Aucun jeu, fichier BIOS ou clé de chiffrement n'est inclus, et l'app ne télécharge pas de jeux.

Systèmes pris en charge : Nintendo 3DS, Nintendo DS, Game Boy, Game Boy Color, Game Boy Advance, NES, SNES, Nintendo 64, PlayStation et PlayStation Portable. La prise en charge de GameCube, Wii, Wii U et PlayStation 2 est expérimentale et peut ne pas atteindre la pleine vitesse.

Fonctions : bibliothèque, sauvegarde rapide, astuces saisies ou importées, retour en arrière, contrôle de la vitesse, dispositions tactiles par système, manettes et claviers externes, multijoueur local et en ligne lorsque le système émulé le permet, synchronisation iCloud des sauvegardes et réglages, affichage externe, captures et enregistrement vidéo.

Mikan n'utilise que des interpréteurs, sans compilation JIT ; les performances varient donc selon le jeu et l'appareil. N'utilisez que des fichiers de jeu et système que vous possédez légalement et avez extraits vous-même.

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan n'est affilié ni à Nintendo, ni à Sony Interactive Entertainment, ni à aucun autre fabricant de consoles. Toutes les marques appartiennent à leurs propriétaires respectifs.
```


## de — German

- Name (5 chars): Mikan
- Subtitle (21 chars): Multi-System-Emulator
- Promotional text (103 chars): Multi-System-Emulator ohne JIT. Eigene Spieldateien importieren und spielen. Alle Funktionen kostenlos.
- Keywords (69 bytes): Emulator,Retro,Spiele,Savestates,Cheats,Netplay,Controller,Bibliothek
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (1300 chars):

```
Mikan ist ein Multi-System-Spielemulator für iPhone und iPad. Er führt Spieldateien aus, die du aus „Dateien“ oder deinem eigenen Speicher importierst. Es sind keine Spiele, BIOS-Dateien oder Verschlüsselungsschlüssel enthalten, und die App lädt keine Spiele herunter.

Unterstützte Systeme: Nintendo 3DS, Nintendo DS, Game Boy, Game Boy Color, Game Boy Advance, NES, SNES, Nintendo 64, PlayStation und PlayStation Portable. Die Unterstützung für GameCube, Wii, Wii U und PlayStation 2 ist experimentell und erreicht möglicherweise keine volle Geschwindigkeit.

Funktionen: Bibliothek, Savestates, selbst eingegebene oder importierte Cheats, Rückspulen, Geschwindigkeitssteuerung, Touch-Layouts pro System, externe Controller und Tastaturen, lokaler und Online-Mehrspielermodus, wo das emulierte System ihn unterstützt, iCloud-Synchronisierung von Spielständen und Einstellungen, externe Anzeige, Screenshots und Videoaufzeichnung.

Mikan nutzt nur Interpreter und keine JIT-Kompilierung, daher hängt die Leistung von Spiel und Gerät ab. Verwende nur Spieldateien und Systemdateien, die du legal besitzt und selbst ausgelesen hast.

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan ist weder mit Nintendo noch mit Sony Interactive Entertainment oder einem anderen Konsolenhersteller verbunden. Alle Marken gehören ihren jeweiligen Eigentümern.
```


## pt — Portuguese (Brazil)

- Name (5 chars): Mikan
- Subtitle (22 chars): Emulador multissistema
- Promotional text (92 chars): Emulador multissistema sem JIT. Importe seus próprios arquivos de jogo e jogue. Tudo grátis.
- Keywords (71 bytes): emulador,retrô,jogos,save states,trapaças,netplay,controle,biblioteca
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (1227 chars):

```
O Mikan é um emulador de jogos multissistema para iPhone e iPad. Ele executa arquivos de jogo que você importa de Arquivos ou do seu próprio armazenamento. Não inclui jogos, arquivos de BIOS nem chaves de criptografia, e o app não baixa jogos.

Sistemas compatíveis: Nintendo 3DS, Nintendo DS, Game Boy, Game Boy Color, Game Boy Advance, NES, SNES, Nintendo 64, PlayStation e PlayStation Portable. O suporte a GameCube, Wii, Wii U e PlayStation 2 é experimental e pode não atingir a velocidade total.

Recursos: biblioteca, save states, trapaças inseridas ou importadas por você, retroceder, controle de velocidade, layouts de toque por sistema, controles e teclados externos, multijogador local e online quando o sistema emulado permite, sincronização de saves e ajustes pelo iCloud, saída para tela externa, capturas e gravação de vídeo.

O Mikan usa apenas interpretadores e não usa compilação JIT, por isso o desempenho varia conforme o jogo e o aparelho. Use apenas arquivos de jogo e de sistema que você possua legalmente e tenha extraído você mesmo.

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

O Mikan não é afiliado à Nintendo, à Sony Interactive Entertainment nem a qualquer outro fabricante de consoles. Todas as marcas pertencem aos respectivos proprietários.
```


## it — Italian

- Name (5 chars): Mikan
- Subtitle (22 chars): Emulatore multisistema
- Promotional text (85 chars): Emulatore multisistema senza JIT. Importa i tuoi file di gioco e gioca. Tutto gratis.
- Keywords (76 bytes): emulatore,retro,giochi,salvataggi rapidi,trucchi,netplay,controller,libreria
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (1197 chars):

```
Mikan è un emulatore di giochi multisistema per iPhone e iPad. Esegue file di gioco importati da File o dal tuo spazio di archiviazione. Non include giochi, file BIOS o chiavi di crittografia e l'app non scarica giochi.

Sistemi supportati: Nintendo 3DS, Nintendo DS, Game Boy, Game Boy Color, Game Boy Advance, NES, SNES, Nintendo 64, PlayStation e PlayStation Portable. Il supporto per GameCube, Wii, Wii U e PlayStation 2 è sperimentale e potrebbe non raggiungere la piena velocità.

Funzioni: libreria, salvataggi rapidi, trucchi inseriti o importati, riavvolgimento, controllo della velocità, layout touch per sistema, controller e tastiere esterni, multigiocatore locale e online quando il sistema emulato lo consente, sincronizzazione iCloud di salvataggi e impostazioni, uscita su display esterno, screenshot e registrazione video.

Mikan usa solo interpreti e nessuna compilazione JIT, quindi le prestazioni variano in base a gioco e dispositivo. Usa solo file di gioco e di sistema che possiedi legalmente e hai estratto personalmente.

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan non è affiliato a Nintendo, Sony Interactive Entertainment o altri produttori di console. Tutti i marchi appartengono ai rispettivi proprietari.
```


## ru — Russian

- Name (5 chars): Mikan
- Subtitle (24 chars): Мультисистемный эмулятор
- Promotional text (95 chars): Мультисистемный эмулятор без JIT. Импортируйте свои файлы игр и играйте. Все функции бесплатны.
- Keywords (92 bytes): эмулятор,ретро,игры,сейвы,читы,нетплей,контроллер
- Support URL: https://mikan.yuki1018.com/support
- Privacy Policy URL: https://mikan.yuki1018.com/privacy
- Marketing URL: https://mikan.yuki1018.com/

Description (1216 chars):

```
Mikan — мультисистемный игровой эмулятор для iPhone и iPad. Он запускает файлы игр, которые вы импортируете из «Файлов» или своего хранилища. Игры, файлы BIOS и ключи шифрования не включены, и приложение не загружает игры.

Поддерживаемые системы: Nintendo 3DS, Nintendo DS, Game Boy, Game Boy Color, Game Boy Advance, NES, SNES, Nintendo 64, PlayStation и PlayStation Portable. Поддержка GameCube, Wii, Wii U и PlayStation 2 экспериментальная и может не достигать полной скорости.

Возможности: библиотека, сейв-стейты, читы, вводимые или импортируемые вами, перемотка назад, управление скоростью, сенсорные раскладки для каждой системы, внешние контроллеры и клавиатуры, локальный и сетевой мультиплеер, где это поддерживает эмулируемая система, синхронизация сохранений и настроек через iCloud, вывод на внешний дисплей, скриншоты и запись видео.

Mikan использует только интерпретаторы и не использует JIT-компиляцию, поэтому производительность зависит от игры и устройства. Используйте только файлы игр и системы, которыми вы владеете законно и которые извлекли сами.

Open source (GPL-3.0-or-later), corresponding source: https://github.com/Yuki-1018/Mikan

Mikan не связан с Nintendo, Sony Interactive Entertainment или другими производителями консолей. Все товарные знаки принадлежат их владельцам.
```


## Notes before entry

1. Re-verify the supported/experimental system list against the actual
   signed build. CI currently builds the Wii U (MeloCafe) core on push
   and PS2 (ARMSX2) with `MIKAN_BUILD_PS2=1`; if either is dropped from
   the submission build, remove it from every description above
   (metadata accuracy, guideline 2.3). Likewise if a listed system is
   hidden because its framework is absent.
2. If the bundled homebrew demo (see `review-notes.md`) ships, add one
   factual sentence about it to each description; do not advertise it
   before it exists.
3. App Store Connect locale names differ slightly from the in-app
   `lproj` names (e.g. pt -> Portuguese (Brazil)); map at entry time.
4. "What's New" for 1.0: not required for a first release. Draft for
   later versions only, with specific changes (guideline 2.3.1).
