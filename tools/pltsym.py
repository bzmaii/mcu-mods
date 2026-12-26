#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Resolve PLT stub addresses to dynamic symbol names via .rela.plt + .dynsym."""
import sys
from elftools.elf.elffile import ELFFile

SO = sys.argv[1]
targets = [int(a, 16) for a in sys.argv[2:]]

with open(SO, "rb") as f:
    elf = ELFFile(f)
    dynsym = elf.get_section_by_name('.dynsym')
    rela_plt = elf.get_section_by_name('.rela.plt')

    syms = list(dynsym.iter_symbols())

    def symname(idx):
        return syms[idx].name if idx < len(syms) else f"<{idx}>"

    # Build GOT-addr -> symbol mapping from rela.plt
    rela_map = {}
    for r in rela_plt.iter_relocations():
        rela_map[r['r_offset']] = r['r_info_sym']

    # PLT entry size
    plt = elf.get_section_by_name('.plt')
    plt_base = plt['sh_addr'] if plt else None
    entry_size = 16

    for t in targets:
        # read the stub
        # find containing segment offset
        def va2off(va):
            for seg in elf.iter_segments():
                if seg['p_type'] == 'PT_LOAD' and seg['p_vaddr'] <= va < seg['p_vaddr'] + seg['p_memsz']:
                    return seg['p_offset'] + (va - seg['p_vaddr'])
            return None
        fo = va2off(t)
        f.seek(fo)
        stub = f.read(16)
        # find 'ff 25 <disp32>' (jmp qword ptr [rip+disp32]) anywhere in the stub
        got = None
        for i in range(len(stub) - 5):
            if stub[i] == 0xff and stub[i+1] == 0x25:
                disp = int.from_bytes(stub[i+2:i+6], 'little', signed=True)
                got = t + i + 6 + disp
                break
        if got is not None:
            symidx = rela_map.get(got)
            name = symname(symidx) if symidx is not None else f"<got {got:#x} unrelocated>"
            print(f"  0x{t:x}  ->  GOT 0x{got:x}  ->  {name}")
        else:
            print(f"  0x{t:x}  ->  (no jmp[rip] found in stub)")
