// One-bit sprites, MSB first. Two palettes share the same bitmap planes.
static const uint16_t wings[]={
    0x0180,0x03c0,0xc3c3,0xe187,0xf99f,0x7ffe,0x3ffc,0x0180,
    0x1ff8,0x0ff0,0x0180,0x07e0,0x03c0,0x0180,0x0180,0
};
static const uint16_t glint[]={
    0x0100,0x0100,0x0100,0x0100,0x0920,0x0540,0x0380,0x7ffc,
    0x0380,0x0540,0x0920,0x0100,0x0100,0x0100,0,0
};
static const uint16_t checks[]={0xf0f0,0xf0f0,0xf0f0,0xf0f0,0x0f0f,0x0f0f,0x0f0f,0x0f0f};
static void sprite(int x,int y,const uint16_t *bits,int scale,Pixel tint,double u){
    for(int d=1;d>=0;d--)for(int j=0;j<16;j++){
        Pixel c=mix(tint,0xffffff,.5+.5*cos(j*.47-u*6));
        for(int i=0;i<16;i++)if(bits[j]&(0x8000>>i))
            rect(x+i*scale+d,y+j*scale+d,scale,scale,d?INK:c);
    }
}
static void overlay(double u,int mode){
    for(int k=0;k<2;k++){
        if(mode!=2 && k!=mode)continue;
        Pixel tint=k?CYAN:0xff486b;
        int base=k?479:0,dir=k?-1:1;
        for(int y=0;y<270;y++){
            int width=29+12*sin(y*.041+u*3);
            for(int i=0;i<width;i++){
                int x=base+dir*i;
                if(checks[(y+(int)(u*24))%8]&(1<<(i%16)))
                    screen[y][x]=mix(screen[y][x],tint,.72*(1.-i/(float)width));
            }
        }
        int ox=k?413:19;
        sprite(ox,21,wings,3,tint,u);
        for(int i=0;i<12;i++){
            int n=2+2*(int)(4+4*sin(i*.74+u*12));
            for(int j=0;j<n;j+=3)rect(ox+4*i,87-j,3,2,j>11?SNOW:tint);
        }
        for(int i=0;i<4;i++){
            int x=base+dir*(53+(hash(i+k*4)%128));
            int y=100+hash(i+6)%109;
            double v=sin(u*5+i*1.8);
            if(v>.1)sprite(x-7,y,glint,v>.86?2:1,tint,u);
        }
    }
}
// Keep the 480-pixel assembly stride. Open an extra 32 pixels per side
// and 18 lines above and below, with independent raster-line timing.
#define OW 544
#define OH 306
static Pixel raster[OH][OW];
static void widePixel(int x,int y,Pixel color){
    if((unsigned)x<W && (unsigned)y<H)screen[y][x]=color;
    else raster[y+18][x+32]=color;
}
static void overscan(double t){
    int mode=t>=6&&t<10?0:t>=20&&t<24?1:t>=31&&t<34?2:-1;
    double u=mode==0?t-6:mode==1?t-20:t-31;
    double open=mode<0?0:fmin(1,4*fmin(u,(mode==2?3:4)-u));
    if(t>=44&&t<50)open=sin((t-44)*M_PI/6);
    for(int j=0;j<OH;j++){
        int y=j-18;
        double wave=.5+.5*sin(t*4+y*.055);
        int reach=open*(23+9*wave);
        double edge=fmin(y,H-1-y)+open*(15+3*sin(t*4));
        Pixel tint=mode==0?0xff2866:mode==1?CYAN:0x8950ff;
        Pixel bar=mix(0x140638,tint,.5+.5*cos(y*.25+t*6));
        if((unsigned)y<H)memcpy(raster[j]+32,screen[y],W*sizeof(Pixel));
        for(int i=0;i<32-reach;i++)
            raster[j][i]=raster[j][OW-1-i]=i==31-reach?bar:0x030216;
        if(edge<0||edge<3){
            Pixel c=edge<-8?0x030216:edge<-6?bar:edge<0?0x10052a:edge<1?SNOW:bar;
            for(int i=0;i<OW;i++)raster[j][i]=c;
        }
        if(mode>=0&&edge>4&&edge<11&&((int)edge%3==0))
            for(int i=0;i<OW;i++)raster[j][i]=bar;
    }
}
