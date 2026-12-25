# UltraServerIDE

Мобильная серверная IDE для iPhone: SSH, PTY-терминал, SFTP файловый менеджер, редактор кода, мониторинг, процессы/systemd/Docker, Git, проекты и быстрые команды.

## Что реально работает
- Профили серверов, пароль или OpenSSH ключ Ed25519/RSA, секреты только в Keychain, Face ID при запуске.
- SSH через Citadel/NIOSSH, PTY терминал xterm-256color, панель ESC/TAB/CTRL/стрелки, быстрые команды и история.
- SFTP: список, папки, создание, переименование, удаление, избранное, скрытые, поиск, загрузка с iPhone, скачивание в Share Sheet.
- Редактор: подсветка ключевых слов и строк, поиск по файлу, размер шрифта, атомарное сохранение через временный файл + mv.
- Мониторинг CPU/RAM/диск/load/uptime/сеть/процессы по RAM, автообновление 3 с.
- Процессы, systemd status/start/stop/restart с подтверждением, логи journalctl, порты.
- Docker ps, Git status/diff/log/pull/commit+push, проекты и быстрые команды.

## Ограничения честно
- Host key в 1.0 acceptAnything: не используй в чужой сети без VPN, проверка отпечатка в следующем релизе.
- Ключи с passphrase пока не поддерживаются.
- iOS не держит SSH вечно в фоне: после долгого сворачивания переподключение.
- LSP автодополнения нет: редактор с подсветкой, не VS Code.
- IPA неподписанный для AltStore/SideStore/LiveContainer, как SharpLab.

## Сборка
GitHub Actions macos-15, XcodeGen, xcodebuild Release iphoneos, codesign ad-hoc, Payload zip в IPA, релиз v1.0.0.
