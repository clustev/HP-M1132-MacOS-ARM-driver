"""Integration gate on a disposable Apple Silicon runner only."""
import http.client
import os
import plistlib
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

def color_document():
    # A one-page A4 PDF with red, blue and black vector shapes. No fonts.
    stream = b'1 0 0 rg 70 550 180 120 re f 0 0 1 rg 270 550 180 120 re f 0 g 70 460 380 20 re f\n'
    objects = [
        b'<</Type /Catalog /Pages 2 0 R>>',
        b'<</Type /Pages /Count 1 /Kids [3 0 R]>>',
        b'<</Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources <<>> /Contents 4 0 R>>',
        b'<</Length %d>>\nstream\n' % len(stream) + stream + b'endstream']
    pdf = bytearray(b'%PDF-1.4\n')
    offsets = []
    for i, body in enumerate(objects,1):
        offsets.append(len(pdf))
        pdf.extend(b'%d 0 obj\n' % i + body + b'\nendobj\n')
    xref = len(pdf)
    pdf.extend(b'xref\n0 5\n0000000000 65535 f \n')
    for offset in offsets: pdf.extend(b'%010d 00000 n \n' % offset)
    pdf.extend(b'trailer\n<</Size 5 /Root 1 0 R>>\nstartxref\n%d\n%%%%EOF\n' % xref)
    path = Path(os.environ['RUNNER_TEMP']) / 'rgb.pdf'
    path.write_bytes(pdf)
    return path

def expected_bands():
    bitmap = Path('.build/TestPage.pbm').read_bytes()
    signature, dims, bits = bitmap.split(b'\n', 2)
    assert signature == b'P4' and dims == b'9921 7015' and len(bits) == 1241 * 7015
    def dots(left, top, right, bottom):
        start, stop = int(left * 9921 / 595 / 8), int(right * 9921 / 595 / 8)
        return sum(int.from_bytes(bits[y*1241+start:y*1241+stop], 'big').bit_count()
                   for y in range(int(top*7015/842), int(bottom*7015/842)))
    title = dots(50, 65, 430, 110)
    samples = [dots(120, y-18, 445, y+5) for y in range(372, 485, 28)]
    steps = [dots(x+3, 220, x+36, 254) for x in range(58, 510, 44)]
    print('Raster content: title, text rows, gray steps', title, samples, steps, flush=True)
    assert title > 10000 and min(samples) > 2500
    assert len(steps) == 11 and all(a < b for a,b in zip(steps, steps[1:]))
    raw = subprocess.check_output([engine/'Resources/bin/foo2zjs-network',
        '-z','2','-P','-L','0','-r','1200x600','-g','9921x7015','-p','9',
        '-s','7','-m','1','-T','3','-n','1'], input=bitmap, timeout=15)
    print('Reference stream bytes:', len(raw), flush=True)
    pos = raw.index(b'JZJZ') + 4
    bands = []
    while True:
        size, kind = struct.unpack_from('>II', raw, pos)
        assert 16 <= size <= len(raw)-pos
        if kind in (4,5,6): bands.append(raw[pos:pos+size])
        if kind == 1: break
        pos += size
    assert bands
    return bands

def read_job(listener, label):
    with listener.accept()[0] as client:
        client.settimeout(25)
        output = bytearray()
        while True:
            block = client.recv(65536)
            if not block: break
            output.extend(block)
    assert b'@PJL' in output and len(output) > 250, output[:200]
    if label == "Test page":
        # Parse records, not the compressed image bytes. ZJI_DMCOPIES is 4.
        offset = output.index(b'JZJZ') + 4
        records, copies, bands = [], [], []
        while True:
            size, kind, count, _, signature = struct.unpack_from('>IIIHH',output,offset)
            assert signature == 0x5a5a and 16 <= size <= len(output)-offset, (size, kind, offset)
            records.append(kind)
            if kind in (4,5,6): bands.append(output[offset:offset+size])
            if kind == 2:
                item = offset + 16
                for _ in range(count):
                    length, key = struct.unpack_from('>IH',output,item)
                    assert length >= 8 and item+length <= offset+size
                    if key == 4:
                        copies.append(struct.unpack_from('>I',output,item+8)[0])
                    item += length
            offset += size
            if kind == 1: break
        assert records.count(0) == records.count(2) == records.count(3) == 1, records
        assert copies == [1], copies
        assert b'JZJZ' not in output[offset:]
        assert bands == reference, (len(bands), len(reference), len(output))
        print('ZjStream: one document, one page, one copy, all image bands identical', flush=True)
    print(label, 'RAW loopback received',len(output),'bytes on',target,flush=True)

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

def check_probe():
    with listener.accept()[0] as check:
        check.settimeout(4)
        assert not check.recv(1), 'Service probe sent data'
    print('Network preflight: driver connected before printing, zero bytes', flush=True)

def session_roundtrip(args, name):
    # Exercise the actual Swift session controller taken from Setup.swift.
    with subprocess.Popen([str(controller), str(helper), *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True) as proc:
        try:
            import select
            assert select.select([proc.stdout], [], [], 40)[0], 'Session startup timed out'
            assert proc.stdout.readline().strip() == 'READY', name
            assert subprocess.run(['launchctl', 'print', label], capture_output=True).returncode != 0
            if args[0] != '--resume': check_probe()
            validate('auto')
            run('/usr/bin/lp','-d',queue,color_document())
            read_job(listener, name)
            time.sleep(1)
        finally:
            proc.stdin.close()
            assert proc.wait(timeout=20) == 0
    assert subprocess.run(['/usr/bin/nc','-z','localhost','8132']).returncode != 0
    print(name, 'session stopped cleanly',flush=True)

controller = Path(os.environ['RUNNER_TEMP']) / 'test-session'
ui = Path('macos/Setup.swift').read_text()
harness = Path(os.environ['RUNNER_TEMP']) / 'SessionTest.swift'
logic = ui[ui.index('struct Reply {'):ui.index('@MainActor final class SetupModel')]
logic = logic.replace('static let bin = (Bundle.main.resourcePath ?? "") + "/Engine/bin/"',
                      'static let bin = (CommandLine.arguments[1] as NSString).deletingLastPathComponent + "/"')
harness.write_text('import Foundation\nimport Network\n' + logic + """
@main struct SessionTest {
    @MainActor static func main() async {
        if CommandLine.arguments[2] == "--network" {
            let probe = NetworkProbe()
            let result = await probe.check("127.0.0.1", CommandLine.arguments[3]) {}
            guard case .connected = result else { exit(4) }
            return
        }
        if CommandLine.arguments[2] == "--page" {
            let result = await TestPrint.send(CommandLine.arguments[3])
            print(result.text)
            exit(result.code)
        }
        let session = PrintSession()
        let result = await session.start(Array(CommandLine.arguments.dropFirst(2)), password: nil)
        if result.code != 0 {
            FileHandle.standardError.write(Data(result.text.utf8))
            exit(2)
        }
        print("READY")
        fflush(stdout)
        _ = readLine()
        await session.stop()
    }
}
""")
run('xcrun', 'swiftc', '-parse-as-library', '-swift-version', '5', str(harness), '-o', str(controller))

assert not state.exists()
assert run(engine/'bin/hp-m1132-queue-state', capture_output=True).stdout.strip() == 'missing'
with socket.socket() as listener:
    listener.bind(('127.0.0.1', 0))
    listener.listen()
    listener.settimeout(35)
    target = f'm1132raw://127.0.0.1:{listener.getsockname()[1]}'
    helper = engine / 'bin/hp-m1132-configure'
    run(controller, helper, '--network', str(listener.getsockname()[1]))
    with listener.accept()[0] as check:
        check.settimeout(4)
        assert not check.recv(1), 'Setup must send no print data'
    print('Network preflight: connection made with zero payload',flush=True)
    page = engine.parent / 'TestPage.pwg'
    assert page.is_file()
    reference = expected_bands()
    try:
        # Exercise the exact reported state (no queue, registration unavailable)
        # on this job's disposable user account. Always restore the test label.
        run('launchctl', 'disable', label)
        try:
            refused = subprocess.run([helper, target], text=True, capture_output=True, timeout=30)
            print('Registration disabled:', refused.returncode, refused.stderr, flush=True)
            assert refused.returncode == 81 and 'as root' not in refused.stderr
            assert run(engine/'bin/hp-m1132-queue-state', capture_output=True).stdout.strip() == 'missing'
            session_roundtrip([target], 'Foreground setup')
            session_roundtrip(['--resume'], 'Foreground resume')
            session_roundtrip([target], 'Foreground reconfigure')
        finally:
            run('launchctl', 'enable', label)
        run(helper, target)
        check_probe()
        plist = Path.home()/'Library/LaunchAgents/com.alessia.hp-m1132.agent.plist'
        assert plistlib.loads(plist.read_bytes())['ProgramArguments'] == [str(engine/'bin/hp-m1132-printer-app'), 'server']
        assert plistlib.loads(plist.read_bytes())['AssociatedBundleIdentifiers'] == ['com.alessia.hp-m1132.setup']
        for mode in ('monochrome' ,'auto','auto-monochrome','bi-level','process-bi-level','process-monochrome','color','invalid-mode'):
            validate(mode)
        import select
        run('/usr/bin/lpoptions','-p',queue,'-o','copies=2')
        try:
            run(controller, helper, '--page', page)
            read_job(listener, 'Test page')
            assert not select.select([listener], [], [], 3)[0], 'Extra TCP job after test page'
        finally:
            run('/usr/bin/lpoptions','-p',queue,'-r','copies')
        run('/usr/bin/lp','-d',queue,color_document())
        read_job(listener, 'Default RGB PDF')
        time.sleep(2)
        run(helper, target)
        check_probe()
        print('Reconfiguration OK',flush=True)
        # Reproduce a failed first connection. PAPPL must finish its original
        # job after recovery, without a second submission from the app.
        with socket.socket() as delayed:
            delayed.bind(('127.0.0.1', 0))
            delayed.settimeout(18)
            run(helper, '--offline', f'm1132raw://127.0.0.1:{delayed.getsockname()[1]}')
            logfile = state / 'driver.log'
            offset = logfile.stat().st_size
            with subprocess.Popen([controller, helper, '--page', page], text=True, stdout=subprocess.PIPE) as proc:
                for _ in range(100):
                    if b'Unable to connect one-way' in logfile.read_bytes()[offset:]: break
                    time.sleep(.1)
                else: raise AssertionError('missing simulated connection error')
                delayed.listen()
                read_job(delayed, 'Test page')
                output, _ = proc.communicate(timeout=20)
                assert proc.returncode == 0 and output.strip().isdigit(), output
                assert not select.select([delayed], [], [], 6)[0], 'duplicate job after reconnect'
            recent = logfile.read_bytes()[offset:]
            assert recent.count(b'Starting print job.') == 1, recent[-1800:]
            assert recent.count(b'Completed, job-impressions-completed=1') == 1, recent[-1800:]
            print('RAW loopback recovery: one job, one sheet after first connection failed', flush=True)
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
