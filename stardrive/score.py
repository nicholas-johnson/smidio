"""64-second tracker adaptation of the Joy theme, Beethoven Symphony 9
finale (Schott, Mainz, 1826), in D, 120 BPM. No samples required."""
import wave
import numpy as np
rate=44100
track=np.zeros((64*rate,2))
rng=np.random.default_rng(9)
tau=2*np.pi

def tone(start,duration,key,gain,voice,pan=0):
    pos=round(rate*start)
    length=min(round(rate*duration),len(track)-pos)
    t=np.arange(length)/rate
    p=t*440*2**((key-69)/12)
    if voice=='brass':
        # Detuned saw stacks with a fast filter sweep and delayed vibrato.
        p+=.037*np.sin(tau*5.6*t)*np.minimum(1,t*4)
        v=np.zeros_like(p)
        for h in range(1,11):
            v+=np.sin(tau*h*p)*np.cos(.0027*tau*h*p)*np.exp(-h*t*.39)/h
        v*=np.minimum(1,t*70)
    elif voice=='bell':
        v=np.sin(tau*p+2.2*np.exp(-12*t)*np.sin(tau*3*p))*np.exp(-3*t)
    elif voice=='bass':
        v=np.sin(tau*p+1.6*np.exp(-18*t)*np.sin(2*tau*p))*np.exp(-2*t)
    elif voice=='kick':
        v=np.sin(tau*(51*t+2.15*(1-np.exp(-73*t))))*np.exp(-13*t)
    elif voice=='snare':
        noise=rng.normal(0,.38,length)
        body=np.sin(tau*(177*t+.65*(1-np.exp(-80*t))))
        v=(body*.8+noise)*np.exp(-21*t)+noise*.68*np.minimum(1,(duration-t)*40)
    elif voice=='tom':
        v=np.sin(tau*p+.9*tau*(1-np.exp(-24*t)))*np.exp(-11*t)
    else:
        v=np.diff(rng.normal(0,.35,length+1))*np.exp(-5*t/duration)
    v*=gain*np.minimum(1,t*800)*np.minimum(1,(duration-t)*110)
    track[pos:pos+length]+=v[:,None]*np.array([1-pan,1+pan])

theme=['FFGA','AGFE','DDEF','F.EE','FFGA','AGFE','DDEF','E.DD',
       'EEFD','EFGFD','EFGFE','DEC','FFGA','AGFE','DDEF','E.DD']
keys=dict(C=61,D=62,E=64,F=66,G=67,A=69)
chords={'D':[38,54,57,62],'A':[33,52,57,61],'G':[31,50,55,59],'B':[35,50,54,59]}
for bar in range(32):
    # Thin out the rescue call, eclipse and dawn. Rebuild for the tow.
    quiet=bar in (8,9,12,13,14,15,25,26,27)
    m=bar%16
    start=bar*2
    notes=theme[m]
    rhythm=([.75,.25,1] if '.' in notes else [.5,.25,.25,.5,.5] if len(notes)==5
            else [.5,.5,1] if m==11 else [.5]*4)
    when=start
    for n,d in zip(notes.replace('.',''),rhythm):
        pitch=keys[n] if n!='C' else 57
        tone(when,d,pitch,.26 if quiet else .13,'bell',-.18)
        if not quiet:
            tone(when,d*.94,pitch,.23,'brass',.12)
            tone(when,d*.91,pitch+12,.14 if bar>=16 else .085,'brass',-.22)
        else:
            tone(when+.187,d,pitch+12,.085,'bell',.6)
        when+=d
    harmony=chords['DADDDADDA G A A D A D D'.replace(' ','')[m]]
    if bar in (0,5,16,20,22,28):tone(start,1.3,0,.19,'hat',-.38)
    for beat in range(4):
        t=start+beat*.5
        if beat==3 and bar in (4,15,19,21,27,30):
            for j in range(4):
                tone(t+j*.125,.27,54-4*j,.4,'tom',.6-.4*j)
            continue
        if quiet:
            if not beat:
                tone(t,1.96,harmony[0],.23,'bass')
                for j,n in enumerate(harmony[1:]):
                    tone(t+j*.06,1.5,n,.105,'bell',.55*(j-1))
            continue
        tone(t,.204,harmony[0],.32,'bass')
        tone(t+.25,.19,harmony[0]+12,.24,'bass')
        if not beat%2 or 20<=bar<25:tone(t,.32,0,.67,'kick')
        if beat==2:tone(t+.25,.24,0,.48,'kick')
        if beat%2:tone(t,.31,0,.56,'snare')
        tone(t,.07,0,.136,'hat',.33)
        tone(t+.25,.22,0,.17,'hat',-.32)
        for j,n in enumerate(harmony[1:]):
            tone(t+.25,.145,n,.082,'brass',.55*(j-1))
        if 16<=bar<25:
            for j in range(4):
                tone(t+j*.125,.12,harmony[[1,2,3,2][j]]+12,.104,'bell',.44*(-1)**j)
# Short stereo room and tape-style saturation.
for delay in (.053,.079,.133):
    n=int(rate*delay)
    track[n:]+=.085*track[:-n,::-1]
track[-22050:]*=np.linspace(1,0,22050)[:,None]
with wave.open('joy.wav','wb') as out:
    out.setparams((2,2,rate,0,'NONE',''))
    out.writeframes((np.tanh(track*1.28)*28600).astype('<i2').tobytes())
