#import <Cocoa/Cocoa.h>
#define W 480
#define H 270
typedef unsigned Pixel;
static Pixel screen[H][W];
extern void column(Pixel *,Pixel *,unsigned);
static void dot(int x,int y,Pixel c){
    if((unsigned)x<W && (unsigned)y<H)screen[y][x]=c;
}
static Pixel mix(Pixel a,Pixel b,double f){
    int t=256*fmax(0,fmin(1,f));
    return ((((a&0xff00ff)*(256-t)+(b&0xff00ff)*t)>>8)&0xff00ff) |
           ((((a&0xff00)*(256-t)+(b&0xff00)*t)>>8)&0xff00);
}
static const unsigned char font[][5]={
{126,9,9,9,126},{127,73,73,73,54},{62,65,65,65,34},{127,65,65,34,28},
{127,73,73,73,65},{127,9,9,9,1},{62,65,73,73,122},{127,8,8,8,127},
{65,65,127,65,65},{32,64,65,63,1},{127,8,20,34,65},{127,64,64,64,64},
{127,2,12,2,127},{127,4,8,16,127},{62,65,65,65,62},{127,9,9,9,6},
{62,65,81,33,94},{127,9,25,41,70},{70,73,73,73,49},{1,1,127,1,1},
{63,64,64,64,63},{31,32,64,32,31},{127,32,24,32,127},{99,20,8,20,99},
{3,4,120,4,3},{97,81,73,69,67},{0,0,95,0,0},{0,96,96,0,0},{0,0,0,0,0}};
static unsigned glyph(char c,int i){
    return i>=5?0:font[c==' '?28:c=='.'?27:c=='!'?26:c-'A'][i];
}
static void type(double t){
    const char *title="STARDRIVE";
    for(int d=5;d>=0;d--)
    for(int y=0;y<42;y++)for(int x=0;x<371;x++){
        int k=x/7;
        if(!(glyph(title[k/6],k%6)&(1<<(y/6))))continue;
        Pixel c=y<19?mix(0x4565ff,0xfaffff,y/17.):y<21?0xffffff:
            y<35?mix(0x380b73,0xff38af,(y-21)/13.):mix(0xff38af,0xffdfbd,(y-35)/6.);
        if(y%6==0 && (!y || !(glyph(title[k/6],k%6)&(1<<(y/6-1)))))c=0xffffff;
        int u=61+x-y/3-d;
        dot(u,13+y+d,d?mix(0x8327bb,0x190840,d/5.):mix(c,0xffffff,1-fabs(u-fmod(t*145,660))/16));
    }
    const char *msg=t<8?"THE LAST GATE   ...   SOS FROM THE LAST FERRY   ...   ":"THREE SHIPS HOME!   ...   THE END   ...   BEETHOVEN   ...   ";
    Pixel gold[28],shade[28];
    for(int i=0;i<28;i++){
        gold[i]=i<13?mix(0xff9229,0xffffeb,i/11.):mix(0xff5420,0xffeb56,(i-13)/14.);
        if(i%4==0)gold[i]=mix(gold[i],0xffffff,.38);
        shade[i]=0x921357;
    }
    for(int d=2;d>=0;d--)for(int x=0;x<W;x++){
        int p=x+(int)(fmod(t,8)*111),y=222+10*sin(x*.029+3*t);
        column(&screen[y+d][x],d?shade:gold,glyph(msg[(p/24)%strlen(msg)],p%24/4));
    }
}
static void sky(double t){
    for(int y=0;y<H;y++){
        Pixel c=y<178?mix(0x040528,0x891d91,pow(y/178.,4)):y<207?
            mix(0x891d91,0xff9464,(y-178)/28.):0x08052a;
        for(int x=0;x<W;x++)screen[y][x]=c;
    }
    unsigned seed=311;
    for(int i=0;i<370;i++){
        seed=seed*1664525+1013904223;
        int x=479-(int)fmod((seed>>16)+t*(10+i%5*20),480),y=seed%185;
        Pixel c=mix(0x393289,0xbaffff,.5+.5*sin(i+t*3));
        dot(x,y,c);
        if(i%17==0)for(int j=-2;j<=2;j++){
            dot(x+j,y,abs(j)<2?c:0x544bb3);dot(x,y+j,abs(j)<2?c:0x544bb3);
        }
    }
    for(int y=-53;y<=53;y++){
        int r=sqrt(2809-y*y);
        if(y>0 && y%9<1+y/14)continue;
        for(int x=-r;x<=r;x++)dot(373+x,142+y,mix(0xfff794,0xff216d,(y+53)/90.));
    }
    for(int l=0;l<2;l++)for(int x=0;x<W;x++){
        double u=x+t*(14+l*20)+l*123;
        int h=181+l*13+9*sin(u*.044)+5*sin(u*.11)+2*sin(u*.29)+sin(u*.78);
        for(int y=h;y<=206;y++)dot(x,y,y==h?0xe85aba:l?0x100935:0x472065);
    }
    for(int y=207;y<H;y++){
        double z=y-198;
        for(int x=0;x<W;x++)
            if(fmod(600/z+t*9,6)<300/(z*z)||fabs(remainder((x-240)/z+t*.65,1.25))*z<.65)
                dot(x,y,mix(0x8428bf,0x21104a,z/56));
    }
    for(int i=0;i<5;i++)for(int x=0;x<W;x++){
        Pixel c=mix(0x4629b7,0x81ffff,1-abs(i-2)/2.);
        dot(x,204+i,c);dot(x,268-i,c);
    }
}
static void ship(int X,int Y,double s,double t,Pixel trim){
    // Horizontal spans between two sloping edges
    void (^panel)(int,int,int,int,int,int,Pixel,Pixel)=
    ^(int y,int h,int a,int b,int c,int d,Pixel top,Pixel bottom){
        for(int j=0;j<round((y+h)*s)-round(y*s);j++){
            double f=j/(round((y+h)*s)-round(y*s));
            int left=X+round((a+(c-a)*f)*s),right=X+round((b+(d-b)*f)*s);
            for(int x=left;x<=right;x++)dot(x,Y+round(y*s)+j,mix(top,bottom,f));
        }
    };
    Pixel w=0xf6ffff,b=0x15153e,m=0x595f9e;
    for(int i=-1;i<=1;i+=2){
        int v=i*9;
        for(int j=-6*s;j<=6*s;j++){
            double a=fabs(j/s)/6;
            int len=(72+9*sin(t*50+j*7))*(1-a)*s;
            for(int k=0;k<len;k++)dot(X-k,Y+round(v*s)+j,
                mix(mix(w,0x00edff,a+k/(42*s)),0x4731ee,k/(double)len));
        }
    }
    panel(-33,24,-5,5,12,57,w,m);
    panel(-32,20,-4,4,10,30,trim,trim);
    panel(-26,15,9,10,30,45,w,0x939bda);
    panel(-15,28,4,40,1,45,w,b);
    panel(-10,10,34,66,10,131,w,0x9daae2);
    panel(0,10,10,134,19,65,m,b);
    panel(-2,3,65,118,50,133,trim,trim);
    panel(-15,6,56,69,46,84,b,b);
    panel(-14,5,57,69,52,80,w,0x008de5);
    panel(-13,4,61,64,65,69,0x10eaff,w);
    panel(-8,7,28,49,31,41,b,m);
    for(int j=0;j<3;j++)panel(-7,5,31+j*5,33+j*5,29+j*5,31+j*5,0x090923,b);
    panel(4,25,19,88,-12,3,w,m);
    panel(6,21,39,66,-8,2,trim,trim);
    panel(9,12,60,71,24,28,w,0xa3b1da);
    panel(27,3,-10,9,-13,3,b,trim);
    for(int v=-9;v<=9;v+=18){
        panel(v-6,12,2,28,2,19,w,b);
        panel(v-4,6,6,40,6,32,w,m);
        panel(v-4,8,-2,4,-2,4,0x1fffff,0x0a84ff);
        panel(v-3,6,-2,1,-2,1,w,w);
        panel(v-3,5,11,17,9,15,trim,trim);
    }
}
#include "story.h"
@interface Display:NSView
@end
@implementation Display {
    NSButton *sound;
}
-(instancetype)initWithFrame:(NSRect)frame {
    if((self=[super initWithFrame:frame])){
        sound=[NSButton buttonWithTitle:@"" target:self action:@selector(toggleSound:)];
        sound.frame=NSMakeRect(NSWidth(self.bounds)-40,4,36,30);
        sound.autoresizingMask=NSViewMinXMargin|NSViewMaxYMargin;
        sound.bordered=NO;
        sound.wantsLayer=YES;
        sound.layer.backgroundColor=[NSColor colorWithRed:.035 green:.025 blue:.14 alpha:.88].CGColor;
        sound.layer.cornerRadius=6;
        sound.imagePosition=NSImageOnly;
        [self addSubview:sound];
        [self updateSoundButton];
    }
    return self;
}
-(void)updateSoundButton {
    BOOL muted=music.volume==0;
    NSString *action=muted?@"Unmute":@"Mute";
    sound.image=[NSImage imageWithSystemSymbolName:muted?@"speaker.slash.fill":@"speaker.wave.2.fill"
                             accessibilityDescription:action];
    sound.contentTintColor=muted?NSColor.systemOrangeColor:NSColor.cyanColor;
    sound.toolTip=[action stringByAppendingString:@" (M)"];
    [sound setAccessibilityLabel:action];
}
-(void)toggleSound:(id)sender {
    music.volume=music.volume?0:.55;
    [self updateSoundButton];
    [self.window makeFirstResponder:self];
}
-(BOOL)acceptsFirstResponder{return YES;}
-(void)keyDown:(NSEvent*)e{
    if(!e.isARepeat && [e.charactersIgnoringModifiers.lowercaseString isEqual:@"m"])[self toggleSound:nil];
    if(e.keyCode==53)[NSApp terminate:nil];
    if([e.charactersIgnoringModifiers.lowercaseString isEqual:@"f"])[self.window toggleFullScreen:nil];
}
-(void)drawRect:(NSRect)rect{
    frame(music.currentTime);
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef bitmap=CGBitmapContextCreate(raster,OW,OH,8,OW*4,cs,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst);
    CGImageRef image=CGBitmapContextCreateImage(bitmap);
    CGContextRef ctx=NSGraphicsContext.currentContext.CGContext;
    CGContextSetInterpolationQuality(ctx,kCGInterpolationNone);
    [[NSColor blackColor]setFill];NSRectFill(self.bounds);
    double scale=fmin(self.bounds.size.width/OW,self.bounds.size.height/OH);
    CGContextDrawImage(ctx,CGRectMake((self.bounds.size.width-OW*scale)/2,(self.bounds.size.height-OH*scale)/2,OW*scale,OH*scale),image);
    CGImageRelease(image);CGContextRelease(bitmap);CGColorSpaceRelease(cs);
}
@end
int main(int argc,char **argv){@autoreleasepool{
    loadAssets();
    if(argc==3 && !strcmp(argv[1],"--frames")){
        for(int i=0;i<atoi(argv[2]);i++){
            frame(i/50.);fwrite(raster,1,sizeof raster,stdout);
        }
        return 0;
    }
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSWindow *win=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,960,540)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    win.title=@"STARDRIVE";
    win.releasedWhenClosed=NO;
    Display *view=[[Display alloc]initWithFrame:win.contentView.bounds];
    win.contentView=view;
    [win center];[win makeKeyAndOrderFront:nil];[win makeFirstResponder:view];
    [NSApp activateIgnoringOtherApps:YES];
    [NSTimer scheduledTimerWithTimeInterval:.02 repeats:YES block:^(NSTimer *timer){
        if(!win.visible && !win.miniaturized)[NSApp terminate:nil];
        view.needsDisplay=YES;
    }];
    if(![music play])return 2;
    [NSApp run];
    return 0;
}}
