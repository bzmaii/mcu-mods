#!/usr/bin/env python3
# -*- encoding: utf-8 -*-
"""Dump specific Hermes HBC functions (by name substring or id) as decompiled JS or disassembly."""
import sys
from hermes_dec.parsers.hbc_file_parser import HBCReader
from hermes_dec.disassembly.hbc_disassembler import disassemble_function
from hermes_dec.decompilation.hbc_decompiler import decompile_function
from hermes_dec.decompilation.defs import HermesDecompiler

BUNDLE = sys.argv[1]
mode = sys.argv[2] if len(sys.argv) > 2 else "dec"  # dec | dis
query = sys.argv[3] if len(sys.argv) > 3 else ""

r = HBCReader()
_f = open(BUNDLE, "rb")
r.read_whole_file(_f)  # keeps _f as r.file_buffer; do not close until done

# Build name -> ids
def name_of(fh):
    return r.strings[fh.functionName] if fh.functionName < len(r.strings) else "<anon>"

targets = []
if query.isdigit():
    targets = [int(query)]
else:
    q = query.lower()
    for i, fh in enumerate(r.function_headers):
        n = name_of(fh)
        if q in n.lower():
            targets.append(i)

print(f"[*] matched {len(targets)} function(s) for query '{query}'")

state = None
if mode == "dec":
    state = HermesDecompiler()
    state.hbc_reader = r
    state.calldirect_function_ids = set()
    state.indent_level = 0

for fid in targets:
    fh = r.function_headers[fid]
    print("\n" + "=" * 70)
    print(f"[Function #{fid} {name_of(fh)}] offset=0x{fh.offset:x} size={fh.bytecodeSizeInBytes} params={fh.paramCount}")
    print("=" * 70)
    if mode == "dis":
        disassemble_function(r, fid, fh)
    else:
        try:
            decompile_function(state, fid)
        except Exception as e:
            print(f"[!] decompile failed: {e}; falling back to disassembly")
            disassemble_function(r, fid, fh)
