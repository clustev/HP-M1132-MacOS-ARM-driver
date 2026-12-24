"""Isolated configuration tests. No real launchd, Keychain or CUPS calls."""
import os
from pathlib import Path
import tempfile
import subprocess

SOURCE = Path('macos/configure-printer.sh').read_text()
NEW = 'abcdef00-1234-4567-8901-abcdef123456'
OLD = '12345678-1234-4567-8901-abcdef123456'
MOCK = r'''#!/bin/bash
cd "$D" || exit 1
cmd=${0##*/}
echo "$cmd $1" >> log
case $cmd in
 uuidgen) echo "$NEW";;
 stat) echo 501;;
 launchctl) case "$1" in
  bootout) echo down > service;;
  bootstrap) echo up > service;;
  asuser) [[ "$S" != cancel ]] || exit 1; echo "FakePass !" ;;
 esac;;
 nc) grep -q up service;;
 hp-m1132-printer-app) case "$1" in
  --smb-save)
    [[ "$S" != keyfail && "$3" == "pc01" && "$4" == "My HP" ]] || exit 1
    if [[ -n "$5" ]]; then read -r line && [[ "$line" == "FakePass !" ]] || exit 1;fi
    touch "saved-$2";;
  --smb-remove) rm -f "saved-$2";;
  devices) printf '%s\n' 'usb://HP/One' '    HP M1132' 'usb://Other' '    Another printer' 'usb://HP/Two' '    HP M1132';;
  printers)
    [[ "$S" != query ]] || exit 1
    if [[ -s "$STATE" ]]; then echo HP_M1132;fi;;
  jobs) if [[ "$S" == busy ]]; then echo "1 processing user job";fi;;
  pause) [[ "$S" != pause ]] || exit 1;;
  delete) : > "$STATE";;
  add) echo "$5" > "$STATE"
    [[ "$S" != add && "$S" != restore ]] || exit 1;;
 esac;;
 lpstat)
   if [[ $1 == -r ]]; then echo 'scheduler is running';exit 0;fi
   [[ -f mac ]] || exit 1
   if [[ $1 == -v ]]; then echo "device for HP_M1132_Native: ipp://localhost:8132/ipp/print/HP_M1132"
   elif [[ "$S" == verify && -f changed ]];then exit 1
   else cat mac;fi;;
 lpadmin) if [[ $1 == -x ]];then rm -f mac;exit 0;fi
    [[ "$S" != lpadmin ]] || exit 1; echo enabled > mac;;
 cupsdisable) [[ "$S" != disable ]] || exit 1;echo disabled > mac; touch changed;;
 cupsenable) echo enabled > mac;;
 cp) [[ "$S" != snapshot && ! ( "$S" == restore && "$2" == *.rollback.* ) ]] || exit 1
     /bin/cp "$@";;
esac
exit 0
'''

def run(case):
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        for sub in ['bin', 'state/lib/smb-profiles', 'base/bin']:
            (d / sub).mkdir(parents=True)
        profiles = d / 'state/lib/smb-profiles'
        state = d / 'state/lib/hp-m1132-printer-app.state'
        state.write_text('' if case == 'first' else 'old')
        if case not in ('first', 'lpadmin'):
            (d / 'mac').write_text('disabled' if case == 'paused' else 'enabled')
        (d / 'service').write_text('up')
        (d / 'plist').touch()
        (profiles / OLD).touch()
        (d / ('saved-' + OLD)).touch()
        mock = d / 'mock'
        mock.write_text(MOCK)
        mock.chmod(0o755)
        (d / 'base/bin/hp-m1132-printer-app').symlink_to(mock)
        script = SOURCE.replace('/Library/PrinterApplications/HP-M1132', str(d/'base'))
        script = script.replace('/Library/Application Support/HP-M1132-Printer-App', str(d/'state'))
        script = script.replace('/Library/LaunchDaemons/com.alessia.hp-m1132-printer-app.plist', str(d/'plist'))
        for command in ['/bin/launchctl', '/usr/bin/nc', '/usr/bin/lpstat', '/usr/sbin/lpadmin',
                        '/usr/sbin/cupsdisable', '/usr/sbin/cupsenable', '/usr/sbin/cupsaccept',
                        '/usr/sbin/chown', '/bin/cp', '/usr/bin/uuidgen', '/usr/bin/stat',
                        '/usr/libexec/cups/backend/smb', '/usr/bin/sudo',
                        '/Applications/HP M1132 Driver.app/Contents/MacOS/HP-M1132-Driver']:
            p = d / 'bin' / Path(command).name
            if case != 'missing' or p.name != 'smb':
                p.symlink_to(mock)
            script = script.replace(command, str(p))
        assert '/Library/' not in script
        args = ['windows-smb', 'Windows SMB', 'pc01', 'My HP', '' if case == 'guest' else r'DOMAIN\ivan']
        if case == 'list':
            args = ['--list-usb']
        if case == 'raw':
            args = ['m1132raw://pc:9100']
        r = subprocess.run(['/bin/bash', '-s', '--', *args], input=script, text=True,
                           capture_output=True, timeout=15, env=dict(os.environ, D=tmp,
                           STATE=str(state), NEW=NEW, S=case))
        if case == 'list':
            assert r.returncode == 0 and r.stdout.splitlines() == ['usb://HP/One', 'usb://HP/Two'], r
            assert state.read_text() == 'old'
            return
        ok = case in ('auth', 'guest', 'paused', 'first', 'raw')
        assert (r.returncode == 0) == ok, (case, r.returncode, r.stderr)
        if ok:
            expected = args[0] if case == 'raw' else 'm1132smb://localhost/' + NEW
            assert state.read_text().strip() == expected, case
        elif case != 'restore':
            assert state.read_text() == 'old', case
            assert (d / 'service').read_text().strip() == 'up', case
        assert (profiles / OLD).exists() != ok, case
        assert (d / ('saved-' + OLD)).exists() != ok, case
        assert (profiles / NEW).exists() == (case in ('auth','guest','paused','first','restore')), case
        assert bool(list(state.parent.glob('*.rollback.*'))) == (case == 'restore'), case
        assert not (state.parent / 'configuring').exists()
        if (d / 'mac').exists():
            expected = 'disabled' if case == 'paused' else 'enabled'
            assert (d / 'mac').read_text().strip() == expected, case

for scenario in ('list','auth','guest','first','raw','paused','missing','cancel','keyfail','busy',
                 'query','disable','pause','snapshot','restore','add','lpadmin','verify'):
    run(scenario)
print('Setup: 18 USB discovery, SMB, RAW, rollback and cancellation scenarios OK')
