// Low-resolution perspective rasterizer. Depth stores reciprocal camera distance.
typedef struct {float x,y,z;} V;
static float depth[H][W];
static float cx,cy,zoom,az,bank;
static V project(V a){
    float y=a.y*cosf(bank)-a.z*sinf(bank), z=a.y*sinf(bank)+a.z*cosf(bank);
    float x=a.x*cosf(az)-z*sinf(az), r=a.x*sinf(az)+z*cosf(az);
    float q=300/(300+r);
    return (V){cx+zoom*x*q,cy+zoom*(y+.19*r)*q,q};
}
static void face(V a,V b,V c,Pixel color){
    a=project(a); b=project(b); c=project(c);
    float dx=b.x-a.x,dy=b.y-a.y,ex=c.x-a.x,ey=c.y-a.y;
    float det=dx*ey-dy*ex;
    if(fabsf(det)<.01)return;
    int left=fmax(0,fmin(a.x,fmin(b.x,c.x))),right=fmin(W-1,fmax(a.x,fmax(b.x,c.x)));
    int top=fmax(0,fmin(a.y,fmin(b.y,c.y))),bottom=fmin(H-1,fmax(a.y,fmax(b.y,c.y)));
    for(int y=top;y<=bottom;y++)for(int x=left;x<=right;x++){
        float u=((x-a.x)*ey-(y-a.y)*ex)/det,v=((y-a.y)*dx-(x-a.x)*dy)/det;
        if(u<-.001||v<-.001||u+v>1.001)continue;
        float q=a.z+u*(b.z-a.z)+v*(c.z-a.z);
        if(q>depth[y][x]){depth[y][x]=q;screen[y][x]=color;}
    }
}
#define P(x,y,z) ((V){x,y,z})
static void craft(float x,float y,float size,float yaw,float roll,Pixel paint,double t,int power){
    cx=x;cy=y;zoom=size;az=yaw;bank=roll;
    memset(depth,0,sizeof depth);
    Pixel white=0xe0faff,blue=0x7c91c6,dark=0x303161;
    V nose=P(75,0,0),top=P(-24,-13,0),belly=P(-32,12,0);
    for(int s=-1;s<=1;s+=2){
        V side=P(-45,0,s*14),tip=P(-59,1,s*60),root=P(31,0,s*6);
        face(top,nose,side,s>0?white:blue);
        face(belly,nose,side,dark);
        face(top,belly,side,blue);
        face(P(-25,-6,12*s),P(64,0,2*s),P(-44,0,15*s),paint);
        face(root,side,tip,s>0?blue:white);
        face(P(8,-1,s*19),P(-45,-1,s*56),P(-28,-1,s*18),paint);
        face(P(-47,-1,s*13),P(-60,-29,s*24),P(-9,-1,s*11),paint);
        face(P(-47,-1,s*14),P(-56,-21,s*23),P(-26,-1,s*14),white);
        V glass=P(5,-18,0),rim=P(3,-8,s*9);
        face(glass,rim,P(37,-5,0),s>0?0x00ddff:0x1565bb);
        face(glass,rim,P(-18,-10,0),0x2c447f);
        face(glass,P(14,-10,s*6),P(23,-9,0),white);
        float z=16*s;
        for(int k=0;k<8;k++){
            float a=k*M_PI/4,b=a+M_PI/4;
            V p=P(-53,8*cos(a),z+8*sin(a)),q=P(-53,8*cos(b),z+8*sin(b));
            face(p,q,P(6,0,z),mix(dark,white,.5-.5*cos(a)));
            face(p,q,P(-53,0,z),power?0xfaffff:0x450928);
            if(power){
                face(p,q,P(-93-7*sin(t*34),0,z),0x008fff);
                face(p,q,P(-77,0,z),0x8effff);
            }
        }
    }
}
static void gate(double t,float radius){
    for(int j=0;j<2400;j++){
        double a=j*.002618+t*.32;
        for(int i=0;i<12;i++){
            float r=radius*(1+i*.013);
            Pixel c=i<3?0xfcffff:i==4?0x00fcff:j%100<15?0x26305c:
                mix(0x34268b,0x5ffaff,.5+.5*cos(a*12-t*4+i*.4));
            dot(339+r*cos(a)*.74,111+r*sin(a),c);
        }
    }
}
