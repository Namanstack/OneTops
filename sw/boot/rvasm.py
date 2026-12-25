#!/usr/bin/env python3
"""
rvasm.py -- tiny RV32I assembler for the PowerGuard-V boot ROM (no toolchain needed)

Usage:  python3 rvasm.py boot.S boot.hex [--base 0x0] [--words 128]

Writes one 32-bit hex word per line ($readmemh format), padded with NOPs to
--words, plus a listing file (.lst) next to the output.

Supported: all RV32I integer instructions used by boot.S / app.S
  R:  add sub sll slt sltu xor srl sra or and
  I:  addi slti sltiu xori ori andi slli srli srai  lb lh lw lbu lhu  jalr
  S:  sb sh sw        B: beq bne blt bge bltu bgeu     U: lui auipc   J: jal
  pseudo: li rd, imm32 (lui+addi or addi) | mv | j label | nop | ret
Syntax: GNU style. Labels "name:", comments "#", registers x0..x31 or ABI
names, immediates decimal / 0x hex / 'c' char, offsets "imm(rs)".
The same .S file also assembles with riscv64-unknown-elf-as -march=rv32i.
"""
import re, sys

ABI = {'zero':0,'ra':1,'sp':2,'gp':3,'tp':4,'t0':5,'t1':6,'t2':7,'s0':8,'fp':8,'s1':9,
       'a0':10,'a1':11,'a2':12,'a3':13,'a4':14,'a5':15,'a6':16,'a7':17,'s2':18,'s3':19,
       's4':20,'s5':21,'s6':22,'s7':23,'s8':24,'s9':25,'s10':26,'s11':27,'t3':28,'t4':29,
       't5':30,'t6':31}

def reg(s):
    s = s.strip()
    if s in ABI: return ABI[s]
    m = re.fullmatch(r'x(\d+)', s)
    if m and int(m.group(1)) < 32: return int(m.group(1))
    raise ValueError("bad register '%s'" % s)

def num(s, labels=None, pc=0):
    s = s.strip()
    if len(s) == 3 and s[0] == s[2] == "'": return ord(s[1])
    if labels is not None and s in labels: return labels[s]
    return int(s, 0)

R = {'add':(0,0),'sub':(0,32),'sll':(1,0),'slt':(2,0),'sltu':(3,0),'xor':(4,0),
     'srl':(5,0),'sra':(5,32),'or':(6,0),'and':(7,0)}
I = {'addi':0,'slti':2,'sltiu':3,'xori':4,'ori':6,'andi':7}
SH = {'slli':(1,0),'srli':(5,0),'srai':(5,32)}
L = {'lb':0,'lh':1,'lw':2,'lbu':4,'lhu':5}
S = {'sb':0,'sh':1,'sw':2}
B = {'beq':0,'bne':1,'blt':4,'bge':5,'bltu':6,'bgeu':7}

def enc_r(f3,f7,rd,a,b): return (f7<<25)|(b<<20)|(a<<15)|(f3<<12)|(rd<<7)|0x33
def enc_i(op,f3,rd,a,imm):
    if not -2048 <= imm <= 2047: raise ValueError("imm %d out of 12-bit range" % imm)
    return ((imm&0xfff)<<20)|(a<<15)|(f3<<12)|(rd<<7)|op
def enc_s(f3,a,b,imm):
    if not -2048 <= imm <= 2047: raise ValueError("offset %d out of range" % imm)
    imm &= 0xfff; return ((imm>>5)<<25)|(b<<20)|(a<<15)|(f3<<12)|((imm&31)<<7)|0x23
def enc_b(f3,a,b,off):
    if off % 2 or not -4096 <= off <= 4094: raise ValueError("branch offset %d" % off)
    o = off & 0x1fff
    return (((o>>12)&1)<<31)|(((o>>5)&0x3f)<<25)|(b<<20)|(a<<15)|(f3<<12)|(((o>>1)&0xf)<<8)|(((o>>11)&1)<<7)|0x63
def enc_u(op,rd,imm20): return ((imm20&0xfffff)<<12)|(rd<<7)|op
def enc_j(rd,off):
    if off % 2 or not -(1<<20) <= off < (1<<20): raise ValueError("jump offset %d" % off)
    o = off & 0x1fffff
    return (((o>>20)&1)<<31)|(((o>>1)&0x3ff)<<21)|(((o>>11)&1)<<20)|(((o>>12)&0xff)<<12)|(rd<<7)|0x6f

def split_li(v):
    v &= 0xffffffff
    lo = v & 0xfff
    if lo >= 0x800: lo -= 0x1000
    hi = ((v - lo) >> 12) & 0xfffff
    return hi, lo

def parse(path):
    """returns list of (mnemonic, operands, source line)"""
    out = []
    for raw in open(path, encoding='utf-8'):
        line = raw.split('#')[0].strip()
        if not line or line.startswith('.'): continue      # directives ignored
        while ':' in line and re.match(r'^[A-Za-z_]\w*:', line):
            lab, line = line.split(':', 1)
            out.append(('LABEL', [lab.strip()], raw.rstrip()))
            line = line.strip()
        if not line: continue
        parts = line.split(None, 1)
        ops = [o.strip() for o in parts[1].split(',')] if len(parts) > 1 else []
        out.append((parts[0].lower(), ops, raw.rstrip()))
    return out

def size(m, ops):
    if m == 'li':
        v = num(ops[1]) & 0xffffffff
        sv = v - (1 << 32) if v >> 31 else v
        return 4 if -2048 <= sv <= 2047 else 8
    return 4

def assemble(items, base):
    labels, pc = {}, base
    for m, ops, _ in items:
        if m == 'LABEL': labels[ops[0]] = pc
        else: pc += size(m, ops)
    words, lst, pc = [], [], base
    for m, ops, src in items:
        if m == 'LABEL': continue
        try:
            ws = encode(m, ops, pc, labels)
        except Exception as e:
            raise SystemExit("error: %s\n  in: %s" % (e, src.strip()))
        for k, w in enumerate(ws):
            lst.append("%08x:  %08x   %s" % (pc + 4*k, w, src.strip() if k == 0 else ''))
        words += ws; pc += 4 * len(ws)
    return words, lst, labels

def mem_op(s):
    m = re.fullmatch(r'(.*)\((\w+)\)', s.strip())
    if not m: raise ValueError("expected imm(reg), got '%s'" % s)
    return (num(m.group(1)) if m.group(1).strip() else 0), reg(m.group(2))

def encode(m, ops, pc, labels):
    if m == 'nop': return [enc_i(0x13,0,0,0,0)]
    if m == 'ret': return [enc_i(0x67,0,0,1,0)]
    if m == 'mv':  return [enc_i(0x13,0,reg(ops[0]),reg(ops[1]),0)]
    if m == 'li':
        rd, v = reg(ops[0]), num(ops[1]) & 0xffffffff
        sv = v - (1 << 32) if v >> 31 else v
        if -2048 <= sv <= 2047: return [enc_i(0x13,0,rd,0,sv)]
        hi, lo = split_li(v)
        return [enc_u(0x37,rd,hi), enc_i(0x13,0,rd,rd,lo)]
    if m == 'j':   return [enc_j(0, labels[ops[0]] - pc)]
    if m == 'jal':
        if len(ops) == 1: return [enc_j(1, labels[ops[0]] - pc)]
        return [enc_j(reg(ops[0]), labels[ops[1]] - pc)]
    if m == 'jalr':
        if len(ops) == 2: off, a = mem_op(ops[1]); return [enc_i(0x67,0,reg(ops[0]),a,off)]
        return [enc_i(0x67,0,reg(ops[0]),reg(ops[1]),num(ops[2]))]
    if m in R:  f3, f7 = R[m]; return [enc_r(f3,f7,reg(ops[0]),reg(ops[1]),reg(ops[2]))]
    if m in I:  return [enc_i(0x13,I[m],reg(ops[0]),reg(ops[1]),num(ops[2]))]
    if m in SH:
        f3, f7 = SH[m]; sh = num(ops[2])
        if not 0 <= sh < 32: raise ValueError("shift amount %d" % sh)
        return [enc_i(0x13,f3,reg(ops[0]),reg(ops[1]),(f7<<5)|sh)]
    if m in L:  off, a = mem_op(ops[1]); return [enc_i(0x03,L[m],reg(ops[0]),a,off)]
    if m in S:  off, a = mem_op(ops[1]); return [enc_s(S[m],a,reg(ops[0]),off)]
    if m in B:  return [enc_b(B[m],reg(ops[0]),reg(ops[1]),labels[ops[2]] - pc)]
    if m == 'lui':   return [enc_u(0x37,reg(ops[0]),num(ops[1]))]
    if m == 'auipc': return [enc_u(0x17,reg(ops[0]),num(ops[1]))]
    raise ValueError("unknown instruction '%s'" % m)

if __name__ == '__main__':
    args = sys.argv[1:]
    base, words_out = 0, None
    if '--base' in args:  i = args.index('--base');  base = int(args[i+1], 0); del args[i:i+2]
    if '--words' in args: i = args.index('--words'); words_out = int(args[i+1], 0); del args[i:i+2]
    src, dst = args
    words, lst, labels = assemble(parse(src), base)
    if words_out is not None:
        if len(words) > words_out: raise SystemExit("error: %d words > %d" % (len(words), words_out))
        words += [0x13] * (words_out - len(words))
    with open(dst, 'w') as f:
        for w in words: f.write('%08x\n' % w)
    with open(dst.rsplit('.', 1)[0] + '.lst', 'w') as f:
        f.write('\n'.join(lst) + '\n')
    print("%s: %d instructions -> %s" % (src, len(lst), dst))
