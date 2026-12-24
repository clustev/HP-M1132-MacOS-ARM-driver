"""Integration gate on a disposable Apple Silicon runner only."""
import http.client
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import time

if os.getenv('RUNNER_ENVIRONMENT') != 'github-hosted' or sys.platform != 'darwin':
    sys.exit('Only run on a disposable GitHub macOS runner')
engine = Path(sys.argv[1]).resolve()
state = Path.home() / 'Library/Application Support/HP M1132 Driver'
label = f'gui/{os.getuid()}/com.alessia.hp-m1132.agent'
queue = 'HP_M1132_Native'

def run(*args, **kw):
    return subprocess.run(args, text=True, timeout=40, check=True, **kw)

def validate(mode):
    def attr(tag, name, value):
        name = name.encode()
        return bytes([tag]) + struct.pack('>H', len(name)) + name + struct.pack('>H', len(value)) + value
    path = '/ipp/print/HP_M1132'
    request = (struct.pack('>BBHIB', 2, 0, 4, 1, 1)
               + attr(0x47, 'attributes-charset', b'utf-8')
               + attr(0x48, 'attributes-natural-language', b'en')
               + attr(0x45, 'printer-uri', ('ipp://localhost:8132' + path).encode())
               + attr(0x49, 'document-format', b'image/pwg-raster')
               + attr(0x22, 'ipp-attribute-fidelity', b'\x01')
               + b'\x02' + attr(0x44, 'print-color-mode', mode.encode()) + b'\x03')
    conn = http.client.HTTPConnection('localhost', 8132, timeout=5)
    conn.request('POST', path, request, {'Content-Type':'application/ipp'})
    response = conn.getresponse()
    data = response.read()
    conn.close()
    assert response.status == 200 and len(data) >= 8, data[:256]
    code = int.from_bytes(data[2:4], 'big')
    print('Validate-Job', mode, hex(code), flush=True)
    assert code == (0x040b if mode == 'invalid-mode' else 0), data[:300]

assert not state.exists()
assert run(engine/'bin/hp-m1132-queue-state', capture_output=True).stdout.strip() == 'missing'
with socket.socket() as listener:
    listener.bind(('127.0.0.1', 0))
    listener.listen()
    listener.settimeout(35)
    target = f'm1132raw://127.0.0.1:{listener.getsockname()[1]}'
    helper = engine / 'bin/hp-m1132-configure'
    try:
        run(helper, target)
        for mode in ('monochrome','auto','auto-monochrome','bi-level','process-bi-level','process-monochrome','color','invalid-mode'):
            validate(mode)
        run('/usr/bin/lp','-d',queue,'-t','HP M1132 Test','-o','print-color-mode=monochrome',
            '-o','ColorModel=Gray','-',input='HP LaserJet M1132\nTEST PRINT\n')
        with listener.accept()[0] as client:
            client.settimeout(25)
            output = bytearray()
            while True:
                block = client.recv(65536)
                if not block: break
                output.extend(block)
        assert b'@PJL' in output and len(output) > 250, output[:200]
        print('RAW loopback received',len(output),'bytes on',target,flush=True)
        time.sleep(2)
        run(helper, target)
        print('Reconfiguration OK',flush=True)
    finally:
        print('State directory:', [p.name for p in state.iterdir()] if state.is_dir() else 'missing')
        if (state/'agent.log').exists(): print((state/'agent.log').read_text(errors='replace')[-1600:])
        print((Path.home()/'Library/LaunchAgents/com.alessia.hp-m1132.agent.plist').read_bytes()[:1800])
        diagnostic = subprocess.run(['launchctl','print',label],text=True,capture_output=True)
        for line in diagnostic.stdout.splitlines():
            if any(k in line for k in ('exit','state =','runs =','program =','pid =','directory =','error =')): print(line)
        if (state/'driver.log').exists(): print((state/'driver.log').read_text(errors='replace')[-3500:])
        subprocess.run(['lpstat','-t'], timeout=5)
        subprocess.run(['launchctl','bootout',label],timeout=10)
        subprocess.run(['lpadmin','-x',queue], timeout=10)
