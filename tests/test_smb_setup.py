"""Isolated configuration tests. No real launchd, Keychain or CUPS calls."""
import os
from pathlib import Path
import tempfile
import subprocess

SOURCE = Path('macos/configure-printer.sh').read_text()
SOURCE = SOURCE.replace('source "$(dirname "$0")/../agent.sh"', Path('macos/agent.sh').read_text())
NEW = 'abcdef00-1234-4567-8901-abcdef123456'
OLD = '12345678-1234-4567-8901-abcdef123456'
MOCK = r'''#!/bin/bash
cd "$D" || exit 1
cmd=${0##*/}
echo "$cmd $1" >> log
case $cmd in
 uuidgen) echo "$NEW";;
 stat) echo "$UID";;
 osascript) [[ "$S" != lpadmin ]] || exit 1; echo enabled > mac;;
 launchctl) case "$1" in
  bootout) echo down > service;;
  bootstrap)
    if [[ "$S" == refusal || ( "$S" == transient && ! -f retried ) ]]; then
      touch retried
      echo "Bootstrap failed: 5: Input/output error" >&2
      echo "Try re-running the command as root for richer errors." >&2
      exit 5
    fi
    if [[ "$S" == raced && ! -f retried ]]; then
      touch retried; echo up > service; exit 5
    fi
    echo up > service;;
  print)
    if [[ "$2" == system/* ]]; then [[ "$S" == legacy ]] || exit 1
    else grep -q up service || exit 1; fi;;
 esac;;
 nc) grep -q up service || exit 1;;
 hp-m1132-printer-app) case "$1" in
  --smb-save)
    [[ "$S" != keyfail && "$3" == "pc01" && "$4" == "My HP" ]] || exit 1
    if [[ -n "$5" ]]; then read -r line || exit 1; [[ "$line" == "FakePass !" ]] || exit 1;fi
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
    dir="$D/state/lib/configuring"
    if [[ "$S" == offline ]]; then
      [[ ! -e "$dir/probe" ]] || exit 1
    else
      [[ "$(head -1 "$dir/probe")" == "$5" ]] || exit 1
      if [[ "$5" == m1132raw* ]]; then expected="$5"; else expected="m1132raw://pc01:445"; fi
      [[ "$(tail -1 "$dir/probe")" == "$expected" ]] || exit 1
      case "$S" in
        denied) printf D > "$dir/answer";;
        unverified) ;;
        *) printf Y > "$dir/answer";;
      esac
    fi
    [[ "$S" != add && "$S" != restore ]] || exit 1;;
 esac;;
 hp-m1132-queue-state)
   if [[ "$S" == cups_down ]];then echo "CUPS недоступен" >&2;exit 69;fi
   if [[ "$S" == conflict ]];then echo "Очередь занята" >&2;exit 73;fi
   if [[ "$S" == retry && ! -e retried ]];then touch retried;exit 69;fi
   if [[ "$S" == verify && -f changed ]];then exit 1;fi
   if [[ ! -f mac ]];then echo missing
   elif grep -q disabled mac;then echo paused
   else echo enabled;fi;;
 lpstat) [[ "$S" == cups_busy ]] && echo job1;;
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
        state = d / 'state/hp-m1132-printer-app.state'
        state.write_text('' if case == 'first' else 'old')
        if case not in ('first', 'lpadmin', 'ru_raw', 'retry', 'cups_down'):
            (d / 'mac').write_text('disabled' if case == 'paused' else 'enabled')
        (d / 'service').write_text('down' if case in ('refusal','raced','transient') else 'up')
        (d / 'plist').touch()
        (d / 'base/agent.plist').touch()
        (d / 'base/hp-m1132-printer-app.conf').touch()
        (profiles / OLD).touch()
        (d / ('saved-' + OLD)).touch()
        mock = d / 'mock'
        mock.write_text(MOCK)
        mock.chmod(0o755)
        (d / 'base/bin/hp-m1132-printer-app').symlink_to(mock)
        (d / 'base/bin/hp-m1132-queue-state').symlink_to(mock)
        script = SOURCE.replace('$(cd "$(dirname "$0")/.." && pwd)', str(d/'base'))
        script = script.replace('$HOME/Library/Application Support/HP M1132 Driver', str(d/'state'))
        script = script.replace('$HOME/Library/LaunchAgents/$LABEL.plist', str(d/'plist'))
        script = script.replace('$HOME/Library/LaunchAgents', str(d/'launch'))
        for command in ['/bin/launchctl', '/usr/bin/nc', '/usr/bin/lpstat', '/usr/sbin/lpadmin',
                        '/usr/sbin/cupsdisable', '/usr/sbin/cupsenable', '/usr/sbin/cupsaccept',
                        '/usr/bin/plutil', '/usr/bin/osascript', '/bin/cp', '/usr/bin/uuidgen', '/usr/bin/stat',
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
        if case in ('transient','raced','legacy','refusal','custom','raw', 'ru_raw', 'retry', 'cups_down', 'conflict'):
            args = ['m1132raw://192.168.77.200:' + ('19100' if case == 'custom' else '9100')]
        if case in ('denied', 'unverified', 'offline'):
            args = ['m1132raw://192.168.77.200:9100']
            if case == 'offline': args.insert(0, '--offline')
        test_file = d / 'configure'
        test_file.write_text(script)
        r = subprocess.run(['/bin/bash', str(test_file), *args], input='' if case == 'cancel' else 'FakePass !\n', text=True,
                           capture_output=True, timeout=15, env=dict(os.environ, D=tmp,
                           STATE=str(state), NEW=NEW, S=case))
        if case in ('refusal','legacy'):
            assert r.returncode == (81 if case == 'refusal' else 80), r
            if case == 'refusal':
                assert 'Bootstrap failed: 5' in r.stderr and 'as root' not in r.stderr
                assert (d/'log').read_text().count('launchctl bootstrap') == 4
            assert 'lpadmin' not in (d/'log').read_text()
            assert state.read_text() == 'old' and not list((d/'launch').glob('.m1132.*'))
            return
        if case == 'list':
            assert r.returncode == 0 and r.stdout.splitlines() == ['usb://HP/One', 'usb://HP/Two'], r
            assert state.read_text() == 'old'
            return
        if case in ('denied', 'unverified'):
            assert r.returncode == (82 if case == 'denied' else 69), r
        ok = case in ('offline','raced','transient','custom','disable','auth', 'guest', 'paused', 'first', 'raw', 'ru_raw', 'retry')
        assert (r.returncode == 0) == ok, (case, r.returncode, r.stderr)
        if case in ('cups_down','conflict'):
            assert 'Запрос очереди' in r.stderr and ' delete' not in (d/'log').read_text(), r
        if case == 'cups_down':
            assert r.returncode == 69 and 'CUPS недоступен' in r.stderr
        if case == 'retry':
            assert (d/'retried').exists()
        if ok:
            expected = args[0] if case in ('transient','raced','legacy','refusal','custom','raw','ru_raw','retry') else 'm1132smb://localhost/' + NEW
            if case == 'offline': expected = args[1]
            assert state.read_text().strip() == expected, case
        elif case != 'restore':
            assert state.read_text() == 'old', case
            assert (d / 'service').read_text().strip() == 'up', case
        assert (profiles / OLD).exists() != ok, case
        assert (d / ('saved-' + OLD)).exists() != ok, case
        assert (profiles / NEW).exists() == (case in ('disable','auth','guest','paused','first','restore')), case
        assert bool(list(state.parent.glob('*.rollback.*'))) == (case == 'restore'), case
        assert not (state.parent / 'configuring').exists()
        if (d / 'mac').exists():
            expected = 'disabled' if case == 'paused' else 'enabled'
            assert (d / 'mac').read_text().strip() == expected, case

for scenario in ('denied','unverified','offline','raced','transient','refusal','legacy','custom','cups_busy','ru_raw','cups_down','retry','conflict','list','auth','guest','first','raw','paused','missing','cancel','keyfail','busy',
                 'query','disable','pause','snapshot','restore','add','lpadmin','verify'):
    run(scenario)
print('Setup: 31 USB discovery, SMB, RAW, rollback and cancellation scenarios OK')
