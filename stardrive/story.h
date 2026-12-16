#import <AVFoundation/AVFoundation.h>
#include "flight.h"
static AVAudioPlayer *music;
static Pixel portraits[480][960];
static void loadAssets(void){
    NSBundle *bundle=NSBundle.mainBundle;
    NSData *data=[NSData dataWithContentsOfFile:[bundle pathForResource:@"pilots" ofType:@"raw"]];
    if(data.length!=sizeof portraits)abort();
    memcpy(portraits,data.bytes,sizeof portraits);
    music=[[AVAudioPlayer alloc]initWithContentsOfURL:[bundle URLForResource:@"joy" withExtension:@"wav"] error:nil];
    if(!music||fabs(music.duration-64)>.001)abort();
    music.numberOfLoops=-1;
    music.volume=.55;
}
static void label(int x,int y,const char *s,int scale,Pixel color){
    for(;*s;s++,x+=scale*6)
        for(int i=0;i<5*scale;i++)for(int j=0;j<7*scale;j++)
            if(glyph(*s,i/scale)&(1<<(j/scale)))dot(x+i,y+j,color);
}
#define RED 0xff2851
#define CYAN 0x22ffe2
#define GOLD 0xffb421
#define INK 0x080621
#define SNOW 0xfff8df
static unsigned hash(unsigned n){
    n=(n^61)^(n>>16); n*=9; n^=n>>4; n*=0x27d4eb2d; return n^(n>>15);
}
static void rect(int x,int y,int w,int h,Pixel c){
    for(int j=0;j<h;j++)for(int i=0;i<w;i++)dot(x+i,y+j,c);
}
static void stroke(int x,int y,int a,int b,Pixel c){
    int n=1+abs(a-x)+abs(b-y);
    for(int i=0;i<=n;i++)dot(x+(a-x)*i/n,y+(b-y)*i/n,c);
}
#include "titles.h"
static void stars(double t){
    for(int i=0;i<540;i++){
        unsigned h=hash(i);
        int x=479-(int)fmod(h%480+t*(4+i%37),480),y=(h>>12)%270;
        dot(x,y,mix(0x3c3557,0xffffff,.46+.45*sin(t*3+i)));
    }
}
#include "copper.h"
// Slanted anime panels. Sample the original art with a moving crop.
static void panels(double u,int mode){
    for(int y=-18;y<H+18;y++)for(int x=-32;x<W+32;x++){
        int seam=240+(135-y)/3+10*sin(u);
        int k=mode==2?x>seam:mode;
        int X=k?x-200:x;
        int j=(y+25+u*6)*(mode==2?.77:1.0),i=(X+70-u*5)*(mode==2?.91:1.08);
        Pixel c=portraits[j][k*480+(int)fmin(479,fmax(0,i))];
        if(mode!=2 && (k?x<seam-32:x>seam+32)){
            int line=hash(y+(int)(u*12))%53;
            c=mix(INK,k?0x243bd5:0xdb103b,.3+.32*sin(x*.019+u*6)+line*.006);
            if(line<3)c=k?CYAN:RED;
        }
        if(abs(x-seam-(mode==2?0:k?-32:32))<3)c=SNOW;
        widePixel(x,y,c);
    }
    overlay(u,mode);
    if(mode==2){
        impact(u,208,"TOGETHER!",6,GOLD);
    }else if(mode){
        kiraTitle(u);
        if(u>.84)radio(u-.84,0,"KIRA","THEIR CLOCK LOST SEVEN YEARS.",CYAN);
    }else{
        novaTitle(u);
        if(u>.97)radio(u-.97,1,"NOVA","THAT SOS... MY SISTER SENT IT!",0xff6588);
    }
}
static void city(double t,int layer){
    int step=19+layer*12,offset=t*(35+layer*73);
    for(int x=0;x<W;x++){
        int v=x+offset,i=v/step,k=v%step;
        unsigned h=hash(i+layer*201);
        int roof=130+layer*47+h%78+(k<4?10:0);
        Pixel wall=layer==0?0x563479:layer==1?0x20154a:0x090827;
        if(k==8&&i%2)stroke(x,roof-26,x,roof,RED);
        for(int y=roof;y<H;y++){
            Pixel c=k<2?0xd55794:wall;
            if(k>3&&k%5<3&&y%7<3&&hash(i*91+y/7+k/5)%4==0)c=i%3?0x57beea:GOLD;
            dot(x,y,c);
        }
    }
}
static void chase(double u){
    for(int y=0;y<H;y++)rect(0,y,W,1,mix(0x110c52,0xff6a84,y/180.));
    stars(u);
    for(int y=-64;y<=64;y++){
        int w=sqrt(4096-y*y);
        rect(356-w,87+y,2*w,1,mix(SNOW,0xff94bb,.5+y/128.));
    }
    city(u,0);city(u,1);
    ship(34+u*49,69+17*sin(u*2),.73,u,CYAN);
    ship(-168+u*84,138+22*sin(u*1.6),1.7,u,RED);
    city(u,2);
    if(u<3)whisper(u,219,"SEVEN YEARS AGO",GOLD);
    else whisper(u-3,219,"HER FERRY VANISHED HERE.",CYAN);
}
// Phosphor persistence follows the rotating sweep.
static void radar(double u){
    for(int y=0;y<H;y++)for(int x=0;x<W;x++){
        float a=x-171,b=y-135,r=hypotf(a,b);
        float phase=fmodf(6.284f*2+u*3-atan2f(b,a),6.2832f);
        Pixel c=(x%20==0||y%20==0)?0x08352e:0x041914;
        if(r<122)c=mix(c,0x20ff85,.68*expf(-phase*2));
        if(fabsf(remainderf(r,30))<.68&&r<122)c=0x1d9860;
        dot(x,y,y%2?c:mix(c,0,.23));
    }
    for(int i=0;i<3;i++){
        int x=i?88+u*23:220,y=i?135+(i==1?1:-1)*(53-u*7):135;
        rect(x-3,y-3,7,7,i?CYAN:GOLD);
        stroke(x-13,y+10,x+12,y+10,i?CYAN:GOLD);
    }
    label(316,67,"SOS",5,GOLD);
    label(316,120,"FERRY",3,SNOW);
    label(316,158,u<2?"DRIFTING":"VOICE LINK",2,CYAN);
    if(u>1.2)radio(u-1.2,0,"MIO   ...   FERRY","NOVA... I CAN SEE YOUR LIGHTS!",GOLD);
    for(int i=0;i<100;i++)stroke(316+i,207,316+i,207+sin(i*.31+u*8)*sin(i*.06)*19,CYAN);
}
static void eclipse(double u){
    memset(screen,0,sizeof screen); stars(u*.2);
    for(int y=0;y<H;y++)for(int x=0;x<W;x++){
        float dx=x-290,dy=y-123+dx*.19,r=hypotf(dx,y-123),a=atan2f(y-123,dx);
        float edge=r-68-2*u;
        float disk=fabsf(dy)-7-5*cosf(dx*.04+u);
        float glow=expf(-fabsf(edge)*.077)*(1+.28*sin(a*29-u*5));
        if(edge<0)screen[y][x]=0;
        if(edge<0&&dy<2)continue;
        if(disk<32 && (edge>0||dy>0)){
            glow+=expf(-fabsf(disk)*.13f)*(.7+.3*sin(disk*2+u*8+dx*.03));
        }
        Pixel c=mix(screen[y][x],0xf54005,glow*1.7);
        dot(x,y,mix(c,0xfffbd8,(glow-.5)*2));
    }
    craft(94+u*19,108+22*sin(u),1.18,-.55+u*.41,u*.73,GOLD,u,0);
    if(u<3.4)radio(u,1,"MIO","THE GATE IS PULLING US BACK!",GOLD);
    else radio(u-3.4,0,"NOVA","KIRA! ONE TOW LINE EACH.",0xff6588);
}
static void tow(double u){
    memset(screen,0,sizeof screen);
    for(int y=0;y<H;y++){
        float z=y-41;
        for(int x=0;x<W;x++)
            if(y>53&&(fabsf(remainderf((x-240)/z+u*.55,.32))*z<.6 ||
                fabsf(remainderf(1400/z+u*4,1))<700/(z*z)))
                dot(x,y,0x441477);
    }
    float dx=239+36*sin(u),dy=135+10*cos(u);
    for(int s=-1;s<=1;s+=2){
        float y=dy+s*(83-u*4);
        craft(dx+88,y,.8,-.58,s*.61,s>0?CYAN:RED,u,1);
        double f=fmin(1,u*.67);
        stroke(dx+51,y,dx+51-107*f,y+(dy-y)*f,0xffffff);
    }
    craft(dx-94,dy,1.19,-.58,.41,GOLD,u,0);
    // Extract mesh edges from the flat shaded image.
    for(int y=0;y<H-1;y++)for(int x=0;x<W-1;x++){
        Pixel c=screen[y][x];
        if(c&&c!=0x441477){
            Pixel ink=x<dx?GOLD:y<dy?0xff52bf:CYAN;
            screen[y][x]=c!=screen[y][x+1]||c!=screen[y+1][x]?ink:mix(0,ink,.16);
        }
    }
    label(15,14,"TOW LINK",2,CYAN);
    for(int i=0;i<32;i++)rect(336+i*4,14,3,13,i<u*20?GOLD:0x422248);
    if(u<3)impact(u,220,"LINKING",4,CYAN);
    else {
        impact(u-3,218,"LINE OVERLOAD",4,RED);
        for(int i=0;i<32;i++)rect(336+i*4,14,3,13,mix(RED,GOLD,.5+.5*sin(9*u+i*.18)));
    }
}
static void burn(double u){
    for(int y=0;y<H;y++)for(int x=0;x<W;x++){
        int dx=x-382,dy=y-134;
        int a=(int)(atan2f(dy,dx)*193);
        int r=hypotf(dx,dy);
        unsigned n=hash(a);
        Pixel c=r>55+n%260+30*sin(u*9+a*.02)?INK:SNOW;
        if(n%3==0&&r>130)c=RED;
        if(c==SNOW&&x%5==0&&y%5==0)c=0xf0ae97;
        dot(x,y,c);
    }
    craft(180+50*u,126,1.82,-.45,.34+.12*sin(u*4),RED,u,1);
    if(u<1.5)impact(u,198,"NOW!",7,GOLD);
    else impact(u-1.5,203,"FULL BURN!",6,RED);
}
static void tunnel(double u){
    float X=240+69*sin(u*1.3),Y=135+38*cos(u*1.5);
    for(int y=-18;y<H+18;y++)for(int x=-32;x<W+32;x++){
        float dx=x-X,dy=y-Y,r=hypotf(dx,dy)+1;
        float z=960/r+u*6;
        float a=atan2f(dy,dx)*3.81972f+.4f*z+u*2;
        int band=(int)floorf(a);
        Pixel c=(band+(int)z)&1?0x4821be:0x100c54;
        if(fabsf(remainderf(a,1))<.07)c=band%3?0x31fffd:0xff42bb;
        if(fabsf(remainderf(z,4))<.1)c=0xff88db;
        widePixel(x,y,mix(SNOW,c,(r-9)/52));
    }
    float scale=1.4-u*.205;
    for(int s=-1;s<=1;s+=2){
        stroke(X-34*scale,Y,X+36*scale,Y+s*55*scale,SNOW);
        craft(X+36*scale,Y+s*55*scale,.68*scale,-1.32,.4*s,s>0?CYAN:RED,u,1);
    }
    craft(X-34*scale,Y,scale,-1.38,.3*sin(u*2),GOLD,u,0);
    if(u<2.8)radio(u,0,"NOVA","HOLD ON LITTLE SIS!",0xff6588);
    else if(u<5.25)impact(u-2.8,212,"CLEAR!",5,CYAN);
    if(u>5.3)for(int y=0;y<H;y++)for(int x=0;x<W;x++)
        screen[y][x]=mix(screen[y][x],SNOW,(u-5.3)/.7);
}
static void dawn(double u){
    for(int y=0;y<H;y++){
        int v=y>158?316-y:y;
        Pixel c=mix(0x4a92c9,0xffd697,v/155.);
        if(y>158)c=mix(c,0x13628c,.42);
        rect(0,y,W,1,c);
        int d=v-137;
        if(abs(d)<43){
            int r=sqrt(1849-d*d),wave=y>158?12*sin(y*13+u*4):0;
            rect(148-r+wave,y,2*r,1,SNOW);
        }
        if(y>158)for(int i=0;i<8;i++){
            unsigned h=hash(y*21+i);
            rect((int)(h%480+u*(y-158))%480,y,2+h%23,1,i%3?0x55b9c7:0xffd093);
        }
    }
    for(int i=0;i<45;i++){
        int x=hash(i)%620-90-u*(3+i%7),y=hash(i+55)%94;
        rect(x,y,hash(i+34)%90,1+i%3,0xffe7d2);
    }
    for(int i=-1;i<=1;i++){
        int x=-135+u*114-abs(i)*88,y=100+i*35+8*sin(u+i);
        ship(x,y,i?.47:.86,u,i==0?GOLD:i>0?RED:CYAN);
    }
    if(u<3)radio(u,1,"MIO","NOVA... YOU LOOK SO GROWN UP.",GOLD);
    else radio(u-3,0,"NOVA","YOU STILL HAVE MY JACKET.",0xff6588);
}
static void finale(double u){
    memset(screen,0,sizeof screen);stars(u);
    for(int n=0;n<14;n++){
        double age=u-.52*n;
        if(age<0||age>2)continue;
        int x=60+hash(n)%360,y=46+hash(n+81)%104;
        Pixel c=n%3==0?RED:n%3==1?CYAN:GOLD;
        for(int j=0;j<135;j++){
            double a=j*2.4,r=(1-exp(-age*1.8))*(23+hash(j)%71);
            for(int k=0;k<7;k++){
                double d=r*(1-k*.018);
                rect(x+d*cos(a),y+d*sin(a)+age*age*20,2,2,mix(k?c:SNOW,0,age*.35+k*.035));
            }
        }
    }
    city(u*.05,0);city(u*.05,1);city(u*.05,2);
    if(u<4)whisper(u,115,"MIO ... I ONLY BORROWED IT YESTERDAY.",GOLD);
    else impact(u-4,99,"THE LAST GATE",5,GOLD);
    if(u>=4)whisper(u-4,157,"STARDRIVE   ...   THE END",CYAN);
}
static void frame(double time){
    double t=fmod(time,64);
    if(t<6){
        sky(t);
        craft(116+17*sin(t),96,.72,-.48,.55,CYAN,t,1);
        craft(268+24*cos(t),129,1.55,-.56+.32*sin(t),.54+.22*cos(t),RED,t,1);
        type(t);
    }else if(t<10)panels(t-6,0);
    else if(t<16)chase(t-10);
    else if(t<20)radar(t-16);
    else if(t<24)panels(t-20,1);
    else if(t<31)eclipse(t-24);
    else if(t<34)panels(t-31,2);
    else if(t<40)tow(t-34);
    else if(t<44)burn(t-40);
    else if(t<50)tunnel(t-44);
    else if(t<56)dawn(t-50);
    else finale(t-56);
    overscan(t);
}
