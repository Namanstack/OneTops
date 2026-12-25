import random, sys
seed=int(sys.argv[1]); N=int(sys.argv[2]); random.seed(seed)
M=0xffffffff
def sx(v,b): v&=(1<<b)-1; return v-(1<<b) if v>>(b-1) else v
def R(op,f3,f7,rd,a,b): return (f7<<25)|(b<<20)|(a<<15)|(f3<<12)|(rd<<7)|op
def I(op,f3,rd,a,imm): return ((imm&0xfff)<<20)|(a<<15)|(f3<<12)|(rd<<7)|op
def S(f3,a,b,imm): imm&=0xfff; return ((imm>>5)<<25)|(b<<20)|(a<<15)|(f3<<12)|((imm&31)<<7)|0x23
def B(f3,a,b,imm): imm&=0x1fff; return (((imm>>12)&1)<<31)|(((imm>>5)&0x3f)<<25)|(b<<20)|(a<<15)|(f3<<12)|(((imm>>1)&0xf)<<8)|(((imm>>11)&1)<<7)|0x63
def U(op,rd,imm): return ((imm&0xfffff)<<12)|(rd<<7)|op
def J(rd,imm): imm&=0x1fffff; return (((imm>>20)&1)<<31)|(((imm>>1)&0x3ff)<<21)|(((imm>>11)&1)<<20)|(((imm>>12)&0xff)<<12)|(rd<<7)|0x6f
BASE=0x400  # data region byte address, x31 holds it
prog=[]
prog.append(I(0x13,0,31,0,BASE))
for r in range(1,30): prog.append(U(0x37,r,random.getrandbits(20))); prog.append(I(0x13,0,r,r,random.randint(-2048,2047)))
rr=lambda: random.randint(0,29)
fix=[]; jl=set()
while len(prog)<N:
    k=random.random()
    if k<0.25:
        f3,f7=random.choice([(0,0),(0,32),(1,0),(2,0),(3,0),(4,0),(5,0),(5,32),(6,0),(7,0)])
        prog.append(R(0x33,f3,f7,rr(),rr(),rr()))
    elif k<0.45:
        f3=random.choice([0,2,3,4,6,7,1,5])
        if f3==1: imm=random.randint(0,31)
        elif f3==5: imm=random.randint(0,31)|random.choice([0,0x400])
        else: imm=random.randint(-2048,2047)
        prog.append(I(0x13,f3,rr(),rr(),imm))
    elif k<0.5:
        prog.append(U(random.choice([0x37,0x17]),rr(),random.getrandbits(20)))
    elif k<0.62:
        f3=random.choice([0,1,2,4,5]); sz={0:1,1:2,2:4,4:1,5:2}[f3]
        off=random.randrange(0,256,sz); prog.append(I(0x03,f3,rr(),31,off))
    elif k<0.74:
        f3=random.choice([0,1,2]); sz=[1,2,4][f3]
        off=random.randrange(0,256,sz); prog.append(S(f3,31,rr(),off))
    elif k<0.86:
        f3=random.choice([0,1,4,5,6,7]); skip=random.randint(1,4)
        fix.append((len(prog),'B',f3,rr(),rr(),skip)); prog.append(0)
    elif k<0.92:
        skip=random.randint(1,3); fix.append((len(prog),'J',0,rr(),0,skip)); prog.append(0)
    else:
        # auipc rX,0 ; jalr rY, rX, 12  -> skips 1 instr
        rx=30; prog.append(U(0x17,rx,0)); jl.add(len(prog)); prog.append(I(0x67,0,rr(),rx,12))
        prog.append(I(0x13,0,rr(),rr(),random.randint(-100,100)))
for _ in range(8): prog.append(0x13)
for (i,t,f3,a,b,skip) in fix:
    tg=i+skip+1
    while tg in jl: tg+=1
    prog[i]= B(f3,a,b,4*(tg-i)) if t=='B' else J(a,4*(tg-i))
prog.append(0x00100073)  # ebreak = end
# ---- ISS ----
x=[0]*32; mem=bytearray(4096); pc=0
def rd8(a): return mem[a]
def ld(a,n): return int.from_bytes(mem[a:a+n],'little')
def st(a,v,n): mem[a:a+n]=(v&((1<<(8*n))-1)).to_bytes(n,'little')
steps=0
while True:
    ins=prog[pc//4]; steps+=1
    if steps>20000: print('LOOP'); sys.exit(3)
    if ins==0x00100073: break
    op=ins&0x7f; rd=(ins>>7)&31; f3=(ins>>12)&7; a=x[(ins>>15)&31]; b=x[(ins>>20)&31]; f7=ins>>25
    ii=sx(ins>>20,12); npc=pc+4; w=None
    if op==0x37: w=ins&0xfffff000
    elif op==0x17: w=(pc+(ins&0xfffff000))&M
    elif op==0x6f:
        imm=sx(((ins>>31)<<20)|(((ins>>12)&0xff)<<12)|(((ins>>20)&1)<<11)|(((ins>>21)&0x3ff)<<1),21); w=pc+4; npc=(pc+imm)&M
    elif op==0x67: w=pc+4; npc=(a+ii)&M&~1
    elif op==0x63:
        imm=sx(((ins>>31)<<12)|(((ins>>7)&1)<<11)|(((ins>>25)&0x3f)<<5)|(((ins>>8)&0xf)<<1),13)
        sa,sb=sx(a,32),sx(b,32)
        t={0:a==b,1:a!=b,4:sa<sb,5:sa>=sb,6:a<b,7:a>=b}[f3]
        if t: npc=(pc+imm)&M
    elif op==0x03:
        ad=(a+ii)&M; n={0:1,1:2,2:4,4:1,5:2}[f3]; v=ld(ad,n)
        w= sx(v,8)&M if f3==0 else sx(v,16)&M if f3==1 else v
    elif op==0x23:
        ad=(a+sx(((ins>>25)<<5)|((ins>>7)&31),12))&M; st(ad,b,[1,2,4][f3])
    elif op in (0x13,0x33):
        bb= ii&M if op==0x13 else b; sh=bb&31
        if f3==0: w=(a-bb) if (op==0x33 and f7==32) else (a+bb)
        elif f3==1: w=a<<sh
        elif f3==2: w=int(sx(a,32)<sx(bb,32))
        elif f3==3: w=int(a<(bb&M))
        elif f3==4: w=a^bb
        elif f3==5: w=(sx(a,32)>>sh) if (f7&32) else (a>>sh)
        elif f3==6: w=a|bb
        else: w=a&bb
    if w is not None and rd: x[rd]=w&M
    pc=npc
with open('imem.hex','w') as f:
    for i in range(1024): f.write('%08x\n'%(prog[i] if i<len(prog) else 0x13))
with open('exp.txt','w') as f:
    for r in range(1,32): f.write('%08x\n'%x[r])
    for i in range(0,4096,4): f.write('%08x\n'%ld(i,4))
print("prog",len(prog),"steps",steps)
