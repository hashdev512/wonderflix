import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/system/accessibility_animation_preference.dart';
import 'package:wonderflix/core/system/default_animation_preference.dart';
import 'package:wonderflix/core/system/windows_animation_pref.dart';

void main() {
  const osRelease = 'NAME="CachyOS Linux"\n'
      'PRETTY_NAME="CachyOS"\n'
      'ID=cachyos\n'
      'ID_LIKE=arch\n';

  test('linuxSystemLine: nome, desktop, sessione e kernel', () {
    expect(
        linuxSystemLine(
          osRelease: osRelease,
          env: const {
            'XDG_CURRENT_DESKTOP': 'KDE',
            'XDG_SESSION_TYPE': 'wayland',
          },
          kernel: '7.3.8-1-cachyos',
        ),
        'CachyOS · KDE · wayland · 7.3.8-1-cachyos');
  });

  test('linuxSystemLine: senza PRETTY_NAME vale NAME, poi "Linux"', () {
    expect(
        linuxSystemLine(
          osRelease: "NAME='Debian GNU/Linux'\nID=debian\n",
          env: const {'XDG_SESSION_TYPE': 'x11'},
          kernel: '6.1.0',
        ),
        'Debian GNU/Linux · x11 · 6.1.0');
    expect(
        linuxSystemLine(
          osRelease: '# commento\nID=strano\n',
          env: const {},
          kernel: '6.1.0',
        ),
        'Linux · 6.1.0');
    expect(linuxSystemLine(osRelease: '', env: const {}, kernel: ''), 'Linux');
  });

  test('linuxSystemLine: PRETTY_NAME vuoto, spazi e sequenze di escape', () {
    expect(
        linuxSystemLine(
          osRelease: 'PRETTY_NAME=""\nNAME=Fedora\n',
          env: const {},
          kernel: '6.8',
        ),
        'Fedora · 6.8');
    expect(
        linuxSystemLine(
          osRelease: 'PRETTY_NAME="Ubuntu 24.04.1 LTS"\r\n',
          env: const {'XDG_CURRENT_DESKTOP': 'ubuntu:GNOME'},
          kernel: '6.8.0-45-generic',
        ),
        'Ubuntu 24.04.1 LTS · ubuntu:GNOME · 6.8.0-45-generic');
    expect(
        linuxSystemLine(
          osRelease: r'PRETTY_NAME="Arch \"Linux\""',
          env: const {},
          kernel: '',
        ),
        'Arch "Linux"');
  });

  test('linuxSystemLine: XDG_SESSION_TYPE assente o vuoto, niente pezzo', () {
    expect(
        linuxSystemLine(
          osRelease: osRelease,
          env: const {'XDG_CURRENT_DESKTOP': 'KDE', 'XDG_SESSION_TYPE': ''},
          kernel: '7.3.8',
        ),
        'CachyOS · KDE · 7.3.8');
  });

  test('HostPlatform: isAndroid e isDesktop', () {
    expect(
      HostPlatform.values,
      unorderedEquals([
        HostPlatform.windows,
        HostPlatform.linux,
        HostPlatform.android,
        HostPlatform.androidTv,
        HostPlatform.web,
      ]),
    );
    expect(HostPlatform.windows.isAndroid, isFalse);
    expect(HostPlatform.windows.isDesktop, isTrue);
    expect(HostPlatform.linux.isAndroid, isFalse);
    expect(HostPlatform.linux.isDesktop, isTrue);
    expect(HostPlatform.android.isAndroid, isTrue);
    expect(HostPlatform.android.isDesktop, isFalse);
    expect(HostPlatform.androidTv.isAndroid, isTrue);
    expect(HostPlatform.androidTv.isDesktop, isFalse);
    expect(HostPlatform.web.isAndroid, isFalse);
    expect(HostPlatform.web.isDesktop, isFalse);
  });

  test('createAnimationPreference: sceglie la preferenza per piattaforma', () {
    expect(
      createAnimationPreference(platform: HostPlatform.windows),
      isA<WindowsAnimationPreference>(),
    );
    expect(
      createAnimationPreference(platform: HostPlatform.linux),
      isA<AccessibilityAnimationPreference>(),
    );
    expect(
      createAnimationPreference(platform: HostPlatform.android),
      isA<AccessibilityAnimationPreference>(),
    );
    expect(
      createAnimationPreference(platform: HostPlatform.androidTv),
      isA<AccessibilityAnimationPreference>(),
    );
  });
}
