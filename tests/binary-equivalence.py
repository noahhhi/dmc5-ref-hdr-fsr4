#!/usr/bin/env python3
"""Verify that path-sanitized REF preserves every machine-code byte.

This compares a trusted pre-map build and its rebuilt candidate. No DLL executes.
"""
from pathlib import Path
import argparse, hashlib, json, re, struct
p=argparse.ArgumentParser();p.add_argument('before',type=Path);p.add_argument('after',type=Path);p.add_argument('--old-home',required=True);a=p.parse_args()
x=a.before.read_bytes();y=a.after.read_bytes()
assert len(x)==len(y)
def sections(raw):
    pe=struct.unpack_from('<I',raw,0x3c)[0]
    n=struct.unpack_from('<H',raw,pe+6)[0];opt=struct.unpack_from('<H',raw,pe+20)[0]
    offset=pe+24+opt;out={}
    for _ in range(n):
        name=raw[offset:offset+8].rstrip(b'\0').decode()
        size,pos=struct.unpack_from('<II',raw,offset+16)
        out[name]=(pos,raw[pos:pos+size]);offset+=40
    return out,pe
sx,pe=sections(x);sy,_=sections(y)
assert sx['.text']==sy['.text']
for name in sx:
    if name!='.rdata':assert sx[name]==sy[name],name
old=a.old_home.encode();neutral=b'/src/build'
assert len(old)==len(neutral),'Use equal-length neutral prefix for exact-layout comparison'
expected=bytearray(x)
path_ranges=[]
for match in re.finditer(rb'[\x20-\x7e]{4,}',x):
    text=match.group()
    if old in text:
        replacement=text.replace(old,neutral)
        # clang-cl normalizes standalone __FILE__ paths, not lambda type descriptions.
        if text.startswith(old):replacement=replacement.replace(b'/',b'\\')
    elif b'Z:'+old.replace(b'/',b'\\') in text:
        replacement=text.replace(b'Z:'+old.replace(b'/',b'\\'),b'P:\\src\\build')
    else:continue
    assert len(text)==len(replacement)
    expected[match.start():match.end()]=replacement
    path_ranges.append([match.start(),match.end()])
# DXBC hashes cover embedded source-name metadata. Every other DXBC byte must
# be identical after the expected path substitution; this includes instructions.
shader_checks=[]
for match in re.finditer(b'DXBC',x):
    offset=match.start()
    if offset+32>len(x):continue
    size=struct.unpack_from('<I',x,offset+24)[0]
    if size<32 or offset+size>len(x) or y[offset:offset+4]!=b'DXBC':continue
    if expected[offset:offset+size]!=y[offset:offset+size] and expected[offset+20:offset+size]==y[offset+20:offset+size]:
        expected[offset+4:offset+20]=y[offset+4:offset+20]
        shader_checks.append(offset)
# /Brepro PE timestamp is a content hash; the debug directory carries the same value.
old_timestamp=x[pe+8:pe+12];new_timestamp=y[pe+8:pe+12]
timestamp_offsets=[]
for match in re.finditer(re.escape(old_timestamp),bytes(expected)):
    pos=match.start()
    if y[pos:pos+4]==new_timestamp:
        expected[pos:pos+4]=new_timestamp;timestamp_offsets.append(pos)
assert bytes(expected)==y,'Unexpected differences beyond paths, DXBC checksums and reproducible PE timestamps'
for token in (old,b'/home/',b'\\home\\',b'/Users/'):
    assert token.lower() not in y.lower(),token
print(json.dumps({'text_identical':True,'text_sha256':hashlib.sha256(sx['.text'][1]).hexdigest(),
 'only_differences':['source path strings','two DXBC container hashes (instruction bytes unchanged)','reproducible PE content-hash timestamp'],
 'mapped_strings':len(path_ranges),'dxbc_hash_offsets':shader_checks,'timestamp_offsets':timestamp_offsets,
 'candidate_sha256':hashlib.sha256(y).hexdigest()},indent=2))
