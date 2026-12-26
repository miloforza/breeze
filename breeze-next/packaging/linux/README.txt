Breeze for Linux x86-64

Run ./breeze-desktop from the extracted folder, or make the AppImage
executable and run it. The AppImage brings the player library with it, so it
also runs on a Steam Deck. The extracted folder uses your distribution's
libraries:

Fedora: gtk3 libsecret mpv-libs sqlite-libs libglvnd-gles libXi libX11
Ubuntu 24.04: libgtk-3-0t64 libsecret-1-0 libmpv2 libsqlite3-0 libgles2 libxi6 libx11-6

Fedora can install the .rpm, Ubuntu and Debian the .deb.

Use a desktop session with Secret Service support (such as KDE Wallet)
for secure credential storage. If FUSE is unavailable, pass
--appimage-extract-and-run to the AppImage.
