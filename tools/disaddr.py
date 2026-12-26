#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Disassemble a function by vaddr, and resolve rip-relative string refs (.rodata)."""
import sys
from elftools.elf.elffile import ELFFile
from capstone import Cs, CS_ARCH_X86, CS_MODE_64

SO = sys.argv[1]
start = int(sys.argv[2], 16)
nbytes = int(sys.argv[3]) if len(sys.argv) > 3 else 256

with open(SO, "rb") as f:
    elf = ELFFile(f)
    base = min(seg['p_vaddr'] for seg in elf.iter_segments() if seg['p_type'] == 'PT_LOAD')

    rodata = elf.get_section_by_name('.rodata')
    rodata_va = rodata['sh_addr'] if rodata else 0
    rodata_data = rodata.data() if rodata else b''

    def va2off(va):
        for seg in elf.iter_segments():
            if seg['p_type'] == 'PT_LOAD':
                if seg['p_vaddr'] <= va < seg['p_vaddr'] + seg['p_memsz']:
                    return seg['p_offset'] + (va - seg['p_vaddr'])
        return None

    def cstr_at(va):
        if rodata_va <= va < rodata_va + len(rodata_data):
            off = va - rodata_va
            end = rodata_data.find(b'\x00', off)
            if end >= 0:
                return rodata_data[off:end].decode('utf-8', 'replace')
        return None

    fo = va2off(start)
    f.seek(fo)
    code = f.read(nbytes)
    md = Cs(CS_ARCH_X86, CS_MODE_64)
    insns = list(md.disasm(code, start))
    for insn in insns:
        comment = ''
        # rip-relative: lea/mov [rip+disp]
        if insn.mnemonic.startswith('lea') and '[rip' in insn.op_str:
            import re
            m = re.search(r'\[rip \+ (0x[0-9a-f]+|-0x[0-9a-f]+)\]', insn.op_str)
            if m:
                disp = int(m.group(1), 16)
                target = insn.address + insn.size + disp
                s = cstr_at(target)
                if s and len(s) < 80 and all(32 <= ord(c) < 127 for c in s):
                    comment = f'; str "{s}"'
                else:
                    comment = f'; -> 0x{target:x}'
        print(f"  {insn.address:08x}: {insn.mnemonic:8s} {insn.op_str:32s} {comment}")
