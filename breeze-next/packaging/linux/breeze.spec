# Preserve Flutter's prebuilt engine, AOT snapshot and $ORIGIN lookup paths.
%global debug_package %{nil}
%global source_date_epoch_from_changelog 0
%global _build_id_links none
%global __spec_install_post %{nil}
%global __provides_exclude_from ^/opt/breeze/
%global __requires_exclude ^lib(flutter_linux_gtk|.*_plugin)\\.so

Name: breeze-desktop
Version: %{desktop_version}
Release: 1
Summary: Breeze music player
License: LicenseRef-Breeze
URL: https://github.com/miloforza/breeze
ExclusiveArch: x86_64
Source0: Breeze-%{version}-linux-x86_64.tar.gz
Source1: install-update
Source2: io.github.miloforza.breeze.policy
Requires: gtk3
Requires: libsecret
Requires: mpv-libs
Requires: sqlite-libs
# Flutter opens these two itself, so no other check finds them missing.
Requires: libglvnd-egl
Requires: libglvnd-gles
Requires: libXi
Requires: libX11
# pactl, to notice which headphones are connected
Recommends: pulseaudio-utils
# for updates from within Breeze
Recommends: polkit
Recommends: curl

%description
Breeze desktop music player with native playback and media controls.

%install
mkdir -p "%{buildroot}/opt/breeze" "%{buildroot}%{_bindir}"
tar -xzf "%{SOURCE0}" --strip-components=1 -C "%{buildroot}/opt/breeze"
ln -s ../../opt/breeze/breeze_next "%{buildroot}%{_bindir}/breeze-desktop"
install -Dm644 "%{buildroot}/opt/breeze/breeze-desktop.desktop" "%{buildroot}%{_datadir}/applications/breeze-desktop.desktop"
install -Dm644 "%{buildroot}/opt/breeze/breeze-desktop.png" "%{buildroot}%{_datadir}/icons/hicolor/512x512/apps/breeze-desktop.png"
install -m755 "%{SOURCE1}" "%{buildroot}/opt/breeze/install-update"
install -Dm644 "%{SOURCE2}" "%{buildroot}%{_datadir}/polkit-1/actions/io.github.miloforza.breeze.policy"

%files
/opt/breeze
%{_bindir}/breeze-desktop
%{_datadir}/applications/breeze-desktop.desktop
%{_datadir}/polkit-1/actions/io.github.miloforza.breeze.policy
%{_datadir}/icons/hicolor/512x512/apps/breeze-desktop.png
