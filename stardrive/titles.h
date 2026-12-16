// Local cue clocks keep movie export and live playback frame independent.
static double settle(double t){
    double a=fmax(0,1-t);
    return a*a*a;
}
static void radio(double age,int right,const char *name,const char *text,Pixel ink){
    int width=12*strlen(text)+24;
    int left=(right?W-width-13:13)+(right?1:-1)*width*settle(age*4);
    int top=215;
    int tab=6*strlen(name)+19;
    int tx=right?left+width-tab:left;
    rect(tx,top-15,tab,15,ink);
    label(tx+9,top-11,name,1,INK);
    for(int y=0;y<32;y++){
        int x=left+5-y/4;
        rect(x,top+y,width,1,INK);
        rect(x+(right?width-4:0),top+y,4,1,ink);
    }
    int count=fmin(strlen(text),age*36);
    char line[40]={0};
    memcpy(line,text,count);
    label(left+12,top+9,line,2,SNOW);
    if(count<strlen(text))rect(left+12+count*12,top+9,8,14,ink);
}
static void impact(double age,int y,const char *text,int scale,Pixel ink){
    int length=strlen(text),origin=(W-(6*length-1)*scale)/2;
    for(int layer=2;layer>=0;layer--)for(int n=0;n<length;n++){
        double t=age-.018*n;
        if(t<0)continue;
        int bounce=settle(t*5)*32+3*sin(t*10)*exp(-t*3);
        for(int j=0;j<7*scale;j++)for(int i=0;i<5*scale;i++){
            if(!(glyph(text[n],i/scale)&(1<<(j/scale))))continue;
            int x=origin+n*6*scale+i+(7*scale/2-j)/4;
            int py=y+j-bounce-(x-240)/32;
            Pixel c=mix(SNOW,ink,(double)j/(6*scale));
            if(layer==2)rect(x-2,py-2,5,8,INK);
            else dot(x,py+layer*3,layer?0x7a1047:c);
        }
    }
}
static void whisper(double age,int y,const char *text,Pixel tint){
    int len=strlen(text);
    for(int j=-13;j<37;j++)for(int x=0;x<W;x++){
        double fade=fmin(1,age*6)*fmin(.85,(25-abs(j-12))*.065);
        screen[y+j][x]=mix(screen[y+j][x],INK,fade);
    }
    for(int i=0;i<len;i++){
        double t=age-i*.026;
        if(t<0)continue;
        int x=241-6*len+i*12+(i-len/2)*settle(t*2);
        int h=y+13*settle(t*3);
        char ch[]={text[i],0};
        label(x+1,h+2,ch,2,INK);
        label(x,h,ch,2,mix(tint,SNOW,t*2));
    }
}

static void kiraTitle(double u){
    int x=26-round(132*settle(u/.55));
    label(x,53,"ICE WING",2,SNOW);
    for(int i=0;i<4;i++){
        double age=u-.24-.12*i;
        if(age<0)continue;
        char letter[]={"KIRA"[i],0};
        int left=26+36*i;
        int top=79+round(69*settle(age/.45)-5*sin(age*12)*exp(-age*4));
        label(left+3,top+3,letter,6,INK);
        label(left,top,letter,6,mix(SNOW,CYAN,age*2.5));
    }
    // A diagonal reflection crosses only the foreground glyphs.
    for(int j=0;j<42;j++){
        int beam=(u-1.1)*245-j/2;
        for(int i=beam-9;i<=beam+9;i++){
            if(i<0||i>=144)continue;
            if(glyph("KIRA"[i/36],i%36/6)&(1<<(j/6)))
                dot(26+i,79+j,mix(CYAN,0xffffff,1-abs(i-beam)/10.));
        }
    }
}

static void novaTitle(double u){
    int head=round(485-176*fmin(1,u/.39));
    for(int i=0;i<9;i++){
        int x=322+i*12;
        if(x<head)continue;
        char ch[]={"FIRE WING"[i],0};
        label(x+1,55,ch,2,INK);
        label(x,53,ch,2,mix(GOLD,SNOW,(u-.39)*4));
    }
    for(int j=0;j<7;j++){
        int len=fmax(0,1.0-(u-.39)*4)*((hash(j)%46)+12);
        for(int k=0;k<len;k++)
            dot(head+k,54+2*j,mix(SNOW,RED,k/(double)len));
    }
    for(int i=0;i<4;i++){
        double age=u-.25-i*.135;
        if(age<0)continue;
        double hit=age-.28;
        int x=322+36*i+round(165*settle(age/.28));
        if(hit>0)x-=round(6*sin(hit*32)*exp(-hit*12));
        for(int j=0;j<27;j++){
            unsigned seed=hash(31*i+j);
            double t=hit-(seed%11)*.008;
            if(t<0||t>.71)continue;
            int px=x+12-t*(34+(seed>>8)%150);
            int py=98+t*((int)((seed>>16)%220)-150)+88*t*t;
            rect(px,py,1+5*(.71-t),1,mix(SNOW,0xff4715,t*1.6));
        }
        char ch[]={"NOVA"[i],0};
        label(x+3,82,ch,6,INK);
        for(int j=0;j<42;j++){
            Pixel c=mix(SNOW,mix(GOLD,0xff5229,j/42.),(hit-.05)*4);
            if(hit<0)rect(x+15,79+j,12+hash(j)%47,1,j%3?RED:GOLD);
            for(int k=0;k<30;k++)
                if(glyph(ch[0],k/6)&(1<<(j/6)))dot(x+k,79+j,j<12?SNOW:c);
        }
    }
}
