#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Find and disassemble a symbol in a stripped Linux ELF .so using capstone+pyelftools."""
import sys
from elftools.elf.elffile import ELFFile
from capstone import Cs, CS_ARCH_X86, CS_MODE_64

SO = sys.argv[1]
query = sys.argv[2].lower()  # substring of symbol name (e.g. mobileDashcamViewerEnabled)

with open(SO, "rb") as f:
    elf = ELFFile(f)

    def resolve(addr):
        # virtual addr -> file offset
        for seg in elf.iter_segments():
            if seg['p_type'] == 'PT_LOAD':
                v = seg['p_vaddr']; m = seg['p_memsz']; off = seg['p_offset']
                if v <= addr < v + m:
                    return off + (addr - v)
        return None

    def read_section_by_name(name):
        s = elf.get_section_by_name(name)
        return s.data() if s else b''

    hits = []
    # search dynamic symbols
    dynsym = elf.get_section_by_name('.dynsym')
    if dynsym:
        for sym in dynsym.iter_symbols():
            if query in sym.name.lower():
                hits.append((sym.name, sym['st_value'], sym['st_size'], 'dynsym'))
    # search symtab if present
    symtab = elf.get_section_by_name('.symtab')
    if symtab:
        for sym in symtab.iter_symbols():
            if query in sym.name.lower():
                hits.append((sym.name, sym['st_value'], sym['st_size'], 'symtab'))

    seen = set()
    for name, val, size, src in hits:
        if (name, val) in seen:
            continue
        seen.add((name, val))
        print(f"[{src}] {name}  addr=0x{val:x}  size={size}")

    if not hits:
        print(f"[!] no symbol matched '{query}' in .dynsym/.symtab; searching .dynstr string refs...")
        for secname in ['.dynstr', '.strtab']:
            d = read_section_by_name(secname)
            if not d:
                continue
            # find the mangled string offsets
            idx = d.find(sys.argv[2].encode() if False else b'mobileDashcamViewerEnabled')
            # (fallback: print where the raw name bytes appear)
        sys.exit(1)

    # disassemble the first symbol with nonzero size
    target = next((h for h in hits if h[2] > 0), hits[0])
    name, val, size, src = target
    fo = resolve(val)
    if fo is None:
        print(f"[!] cannot resolve 0x{val:x} to file offset")
        sys.exit(1)
    f.seek(fo)
    code = f.read(size if size > 0 else 0x400)
    print(f"\n==== disasm {name} @0x{val:x} ({len(code)} bytes) ====")
    md = Cs(CS_ARCH_X86, CS_MODE_64)
    md.detail = False
    for insn in md.disasm(code, val):
        print(f"  {insn.address:08x}: {insn.mnemonic:8s} {insn.op_str}")
