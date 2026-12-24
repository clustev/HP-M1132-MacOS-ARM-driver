#!/usr/bin/env python3
import hashlib, os, shutil, subprocess, sys
from pathlib import Path

exe = Path(sys.argv[1]).resolve()
dst = Path(sys.argv[2]).resolve()
dst.mkdir(parents=True, exist_ok=True)
SYSTEM = ('/System/Library/', '/usr/lib/')

def otool(path):
    out = subprocess.check_output(['otool','-L',str(path)], text=True)
    return [line.strip().split(' (',1)[0] for line in out.splitlines()[1:] if line.strip()]

def digest(path):
    h = hashlib.sha256()
    with open(path, 'rb') as fp:
        for chunk in iter(lambda: fp.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()

def rpaths(owner):
    out = subprocess.check_output(['otool', '-l', str(owner)], text=True, errors='replace')
    lines = out.splitlines()
    result = []
    for i, line in enumerate(lines):
        if line.strip() == 'cmd LC_RPATH':
            for candidate in lines[i + 1:i + 8]:
                stripped = candidate.strip()
                if stripped.startswith('path '):
                    result.append(stripped[5:].rsplit(' (offset ', 1)[0])
                    break
    return result

def resolve(dep, owner):
    if dep.startswith(SYSTEM): return None
    if dep.startswith('@executable_path/'):
        p = exe.parent / dep[len('@executable_path/'):]
        return p.resolve() if p.exists() else None
    if dep.startswith('@loader_path/'):
        p = owner.parent / dep[len('@loader_path/'):]
        return p.resolve() if p.exists() else None
    if dep.startswith('@rpath/'):
        tail = dep[len('@rpath/'): ]
        bases = [owner.parent]
        for rp in rpaths(owner):
            rp = rp.replace('@loader_path', str(owner.parent)).replace('@executable_path', str(exe.parent))
            if not rp.startswith('@'):
                bases.append(Path(rp))
        bases += [Path('/opt/homebrew/lib'), Path('/usr/local/lib')]
        for base in bases:
            p = base / tail
            if p.exists(): return p.resolve()
        return None
    p = Path(dep)
    return p.resolve() if p.is_absolute() and p.exists() else None

queue=[exe]; seen={}
while queue:
    owner=queue.pop(0)
    for dep in otool(owner):
        if dep.startswith(SYSTEM):
            continue
        src=resolve(dep, owner)
        if not src:
            raise SystemExit(f'unresolved non-system Mach-O dependency in {owner}: {dep}')
        if str(src).startswith(SYSTEM):
            continue
        leaf=src.name
        if leaf in seen:
            if seen[leaf] != src and digest(seen[leaf]) != digest(src):
                raise SystemExit(f'dylib basename collision: {leaf}: {seen[leaf]} vs {src}')
            continue
        seen[leaf]=src
        target=dst/leaf
        if target.exists() and digest(target) != digest(src):
            raise SystemExit(f'dylib destination collision: {target} differs from {src}')
        shutil.copy2(src,target)
        queue.append(src)

# Rewrite executable dependencies to the bundled rpath.
if seen and '@executable_path/../lib' not in rpaths(exe):
    subprocess.run(['install_name_tool','-add_rpath','@executable_path/../lib',str(exe)], check=True)
for dep in otool(exe):
    if dep.startswith(SYSTEM):
        continue
    src=resolve(dep, exe)
    if not src:
        raise SystemExit(f'unresolved dependency while rewriting {exe}: {dep}')
    if src.name in seen:
        subprocess.check_call(['install_name_tool','-change',dep,'@rpath/'+src.name,str(exe)])

# Rewrite copied dylibs to load each other from the same directory.
for leaf, src in seen.items():
    target=dst/leaf
    subprocess.run(['install_name_tool','-id','@rpath/'+leaf,str(target)], check=True)
    for dep in otool(target)[1:]:
        resolved=resolve(dep, src)
        if resolved and resolved.name in seen:
            subprocess.check_call(['install_name_tool','-change',dep,'@loader_path/'+resolved.name,str(target)])
    subprocess.run(['codesign','--force','--sign','-',str(target)], check=True)
for owner in [exe] + [dst/name for name in seen]:
    for dep in otool(owner):
        if dep.startswith(SYSTEM):
            continue
        if not dep.startswith(('@loader_path/', '@rpath/', '@executable_path/')) or not resolve(dep, owner) in [dst/name for name in seen]:
            raise SystemExit(f'Unresolved bundled load command in {owner}: {dep}')
print(f'bundled {len(seen)} non-system dylibs')
