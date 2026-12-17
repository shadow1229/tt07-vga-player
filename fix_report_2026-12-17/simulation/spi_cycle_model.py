# Cycle-level Python transliteration of the SPI / row-buffer part of the always-block in
# src/tt_vga_player.v (+ the counters of VgaSyncGen.v), driven against a behavioural W25Q "6Bh"
# flash model. run(..., new=True) is the modified logic (spi_clk = clk/2), new=False the original.
# It checks the *logic* of the change only; it is NOT a Verilog simulation (see run_sim.sh for that).
# Usage: python3 spi_cycle_model.py        (reads mem.hex next to this file: first 8 frames of the flash image)
import numpy as np, sys, os
MEM=np.array([int(l,16) for l in open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'mem.hex')) if l.strip()],dtype=np.uint8)
M128=(1<<128)-1
def row_bits(addr):
    v=0
    for b in MEM[addr:addr+16]: v=(v<<8)|int(b)
    return v
class Flash:
    """samples IO0 on SCK rising; after cmd(8)+addr(24)+8 dummy clocks drives a nibble on every SCK falling edge."""
    def __init__(s,delay): s.delay=delay; s.reset(); s.pending=[]; s.out=0; s.log=[]
    def reset(s): s.n=0; s.cmd=0; s.addr=0; s.nib=0
    def edge(s,t,cs,sck_prev,sck,io0,oe0):
        if cs: 
            if s.n: s.log.append((s.cmd,s.addr,s.n)); 
            s.reset(); return
        if sck_prev==0 and sck==1:
            if s.n<8: s.cmd=(s.cmd<<1)|(io0 if oe0 else 1)
            elif s.n<32: s.addr=(s.addr<<1)|(io0 if oe0 else 1)
            s.n+=1
        if sck_prev==1 and sck==0 and s.n>=40:
            k=s.n-40; byte=int(MEM[(s.addr+k//2)%MEM.size]); nib=(byte>>4) if k%2==0 else (byte&15)
            s.pending.append((t+s.delay,nib))
    def value(s,t):
        while s.pending and s.pending[0][0]<t: s.out=s.pending.pop(0)[1]
        return s.out
def run(ncycles,delay,new=True,check=True):
    r=dict(cache_row=0,data_row=0,cache_done=0,data_done=0,frame_iter=0,n_frame=0,v_block_q=0,overflow=0,
           spi_oe0=0,spi_sel_on=0,spi_clk_on=0,spi_clk_q=0,spi_phase=0,spi_cmd_on=0,spi_addr_on=0,spi_dummy_on=0,spi_read_on=0,
           spi_cmd_n=0,spi_addr_n=0,spi_dummy_n=0,spi_read_n=0,addr=0,io0=0,hc=0,vc=0,x_px=0,y_px=0)
    fl=Flash(delay); CMD=0b01101011
    st=dict(xfers=0,bad=0,sck_hi=[],sck_lo=[],cs_viol=0,maxhc=0,rows=[])
    sck_prev=0; cs_prev=1; run_len=0; last_sck=0
    for t in range(ncycles):
        c=r; n=dict(r)
        uio_in=fl.value(t)        # value present at the sampling edge
        # ---------------- SPI ----------------
        if new:
            if c['cache_done']==0:
                n['spi_phase']=c['spi_phase']^1
                n['spi_clk_q']=c['spi_clk_on'] if c['spi_phase']==0 else 0
            else:
                n['spi_phase']=0; n['spi_clk_q']=0
            step=(c['cache_done']==0 and c['spi_phase']==1); idle=(c['cache_done']==1)
        else:
            step=(c['cache_done']==0); idle=not step
        if step:
            if c['spi_sel_on']==0: n['spi_sel_on']=1
            else:
                f=(c['spi_clk_on'],c['spi_cmd_on'],c['spi_addr_on'],c['spi_dummy_on'],c['spi_read_on'])
                if f==(0,0,0,0,0):
                    n['spi_oe0']=1; n['spi_cmd_on']=1; n['spi_cmd_n']=0; n['cache_row']=0
                elif c['spi_cmd_on']==1 and f[2:]==(0,0,0):
                    n['spi_clk_on']=1; n['io0']=(CMD>>(7-c['spi_cmd_n']))&1; n['spi_cmd_n']=(c['spi_cmd_n']+1)&15
                    if c['spi_cmd_n']==7:
                        n['spi_cmd_on']=0; n['spi_addr_on']=1; n['spi_addr_n']=0
                        a=c['n_frame']*16*65+c['v_block_q']*16+c['data_done']*16
                        if c['frame_iter']<2 and c['v_block_q']==64: a-=1040
                        n['addr']=a&0xFFFFFF
                elif f==(1,0,1,0,0):
                    n['io0']=(c['addr']>>(23-c['spi_addr_n']))&1; n['spi_addr_n']=(c['spi_addr_n']+1)&127
                    if c['spi_addr_n']==23: n['spi_addr_on']=0; n['spi_dummy_on']=1; n['spi_dummy_n']=0
                elif f==(1,0,0,1,0):
                    n['spi_oe0']=0; n['spi_dummy_n']=(c['spi_dummy_n']+1)&15
                    if c['spi_dummy_n']==7: n['spi_dummy_on']=0; n['spi_read_on']=1; n['spi_read_n']=0
                elif f==(1,0,0,0,1):
                    if 0<c['spi_read_n']<=32: n['cache_row']=((c['cache_row']<<4)|uio_in)&M128
                    if c['spi_read_n']==32: n['spi_read_on']=0; n['cache_done']=1
                    n['spi_read_n']=(c['spi_read_n']+1)&63
        elif idle:
            if (c['spi_clk_on'],c['spi_cmd_on'],c['spi_addr_on'],c['spi_dummy_on'],c['spi_read_on'])==(1,0,0,0,0):
                n['spi_clk_on']=0; n['spi_sel_on']=0
        if c['data_done']==0 and c['cache_done']==1:
            n['data_done']=1; n['cache_done']=0; n['data_row']=c['cache_row']
        n['v_block_q']=(c['vc']>>3)&127
        if c['x_px']==832 and c['y_px']%8==0 and c['cache_done']==1:
            n['cache_done']=0; n['data_row']=c['cache_row']
            st['xfers']+=1
            if check:
                v=c['vc']>>3; exp=row_bits(c['n_frame']*1040+v*16)
                if c['cache_row']!=exp: st['bad']+=1
                st['rows'].append((c['n_frame'],c['frame_iter'],v))
        if c['y_px']==479 and c['x_px']==832: n['frame_iter']=(c['frame_iter']+1)&3
        if c['y_px']==479 and c['x_px']==833 and c['frame_iter']==3: n['n_frame']=c['n_frame']+1; n['frame_iter']=0
        # ---------------- VgaSyncGen ----------------
        if c['data_done']==1:
            if c['hc']<831: n['hc']=c['hc']+1
            else:
                n['hc']=0; n['vc']=c['vc']+1 if c['vc']<519 else 0
            n['x_px']=(c['hc']-192)&1023; n['y_px']=(c['vc']-40)&1023
        r=n
        # ---------------- pins after this edge ----------------
        sck=r['spi_clk_q'] if new else 0
        cs=1-r['spi_sel_on']
        if new:
            if cs!=cs_prev and (sck or sck_prev): st['cs_viol']+=1
            fl.edge(t,cs,sck_prev,sck,r['io0'],r['spi_oe0'])
            if cs==0:
                if sck==last_sck: run_len+=1
                else:
                    (st['sck_hi'] if last_sck else st['sck_lo']).append(run_len); run_len=1; last_sck=sck
            else: run_len=0; last_sck=0
            if cs==0 and r['data_done']: st['maxhc']=max(st['maxhc'],r['hc'])
            sck_prev=sck; cs_prev=cs
        else:
            # original: spi_clk = ~clk & spi_clk_on -> rises half a cycle after this edge, falls at the next edge
            fl.edge(t,cs,1 if c['spi_clk_on'] else 0,0,r['io0'],r['spi_oe0'])       # falling at this edge (if it was running)
            if r['spi_clk_on']: fl.edge(t+0.5,cs,0,1,r['io0'],r['spi_oe0'])          # rising mid-cycle
            if cs: fl.edge(t,cs,0,0,0,0)
    return st,fl
if __name__=='__main__':
    ONE=520*832+2000
    print('one clk = 31.746 ns; "delay" = total round trip chip -> flash -> chip, including the flash output delay')
    print('--- modified logic, 1 refresh (%d clk cycles) per delay'%ONE)
    for d in (0.1,0.9,1.5,1.9,2.1):
        st,fl=run(ONE,d,new=True)
        cmds=sorted(set(hex(c) for c,a,n in fl.log)); ncl=sorted(set(n for c,a,n in fl.log))
        print('  delay %.1f clk (%2.0f ns): row transfers %d, wrong rows %d | flash saw cmd %s, clocks/transaction %s | SCK high width %s clk | CS toggled with SCK high: %d | last hc with CS low: %d'
              %(d,d*31.746,st['xfers'],st['bad'],cmds,ncl,sorted(set(st['sck_hi'])),st['cs_viol'],st['maxhc']))
    N=4*520*832+3000
    st,fl=run(N,0.9,new=True)
    print('--- modified logic, 4 refreshes = frame 0 shown 3 times + frame 1 once (%d clk cycles), delay 0.9 clk'%N)
    print('  row transfers %d, wrong rows %d, transactions %d, all cmd 0x6b: %s, all 72 clocks: %s'%(st['xfers'],st['bad'],len(fl.log),all(c==0x6b for c,a,n in fl.log),all(n==72 for c,a,n in fl.log)))
    print('  (frame, repeat) shown at flash row 20, per refresh:',[(f,i) for f,i,v in st['rows'] if v==20])
    addrs=[a for c,a,n in fl.log]
    print('  first addresses requested:',addrs[:4],'| end of 1st refresh:',addrs[63:68],'| 3rd -> 4th refresh (next frame):',addrs[193:199])
    print('--- original logic, 1 refresh per delay')
    for d in (0.1,0.9,1.1):
        st,fl=run(ONE,d,new=False)
        print('  delay %.1f clk (%2.0f ns): row transfers %d, wrong rows %d'%(d,d*31.746,st['xfers'],st['bad']))
