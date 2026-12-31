// Standalone renderer for the glass study. Outputs an sRGB PPM to stdout.
// Coordinates are measured in picture heights. A surface of revolution
// over a field of damped waves, lit with strips and two large softboxes.
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>
using namespace std;
struct V {
  double x,y,z;
  V operator+(V b)const{return {x+b.x,y+b.y,z+b.z};}
  V operator-(V b)const{return {x-b.x,y-b.y,z-b.z};}
  V operator*(double a)const{return {x*a,y*a,z*a};}
};
double dot(V a,V b){return a.x*b.x+a.y*b.y+a.z*b.z;}
V unit(V a){return a*(1./sqrt(max(1e-12,dot(a,a))));}
double sat(double a){return clamp(a,0.,1.);}
double smooth(double x){double t=sat(x);return t*t*(3-2*t);}
double sq(double a){return a*a;}
double bell(double x,double r){return exp(-sq(x/r));}
double mix(double a,double b,double t){return a+t*(b-a);}
V wine{.38,.0008,.007}, red{1,.001,.008}, fire{1,.064,.025}, rose{1,.32,.27}, white{1,.91,.86};
double rnd(int x,int y){
  unsigned a=unsigned(x)*3423124153u+unsigned(y)*2425677881u;
  a=(a^(a>>16))*0x7feb352du;a=(a^(a>>15))*0x846ca68bu;
  return (a^(a>>16))/4294967296.;
}
double noise(double x,double y){
  int i=floor(x),j=floor(y);double a=smooth(x-i),b=smooth(y-j);
  return mix(mix(rnd(i,j),rnd(i+1,j),a),mix(rnd(i,j+1),rnd(i+1,j+1),a),b);
}
double cloud(double x,double y){
  double sum=0.,amp=.55;
  for(int i=0;i<6;i++){sum+=amp*noise(x,y);amp*=.49;double tmp=x;x=1.6*y+1.28*x;y=-1.6*tmp+1.28*y;}
  return sum;
}
double panel(double x,double w,double blur){return smooth(.5+(w-abs(x))/blur);}
V glass(double x,double y,double a,double rim,double charge){
  // Local coordinates. The cap is tapered into a circular bowl.
  double u=x/a,z=sqrt(max(0.,1.-u*u));
  V N=unit({u,-rim,z});
  V R=N*(2.*N.z)-V{0,0,1};
  double fre=pow(1-N.z,3.), m=abs(u),h=1-y;
  double t=cloud(u*2+1,y*3);
  double caustic=.75*bell(u+.42-.28*y,.38)*bell(y-.76,.18)+
                 .54*bell(u-.68,.28)*bell(y-.60,.22)+.3*bell(y-.23,.21);
  double internal=(.008+.066*sq(u+0.28)+caustic*(.29+t*.28))*charge;
  V c=wine*internal+red*((.009+caustic*.95)*pow(1-N.z,0.58)+.12*bell(y-.86,.075));
  // Trace the distorted horizon through the glass.
  double q=y-.78+.115*u*u-.06*u+.015*t;
  c=c+red*(.33*bell(q,.085)+.34*bell(q+.045,.024)+.75*bell(q-.084,.08))*charge;
  c=c+fire*(1.0*bell(q-.132,.018)*bell(u+.27,.46));
  c=c+rose*(1.75*bell(q-.139,.006)*bell(u+.25,.29));
  double horizon=R.y+.52-.21*R.x;
  c=c+red*(.47*bell(horizon,.077)*smooth((y-.50)*15.)+.35*fre);
  // Curved studio strip on the left shoulder, softbox on the right.

  double p=(u+.69-.075*sin(6*y));
  double width=.021+.12*bell(y-.55,.112);
  c=c+red*(bell(p,width*3)*bell(y-.48,.32)*.87);
  c=c+rose*(bell(p,width*1.1)*bell(y-.51,.205)*.82);
  c=c+white*(panel(p,width*.61,.039)*bell(y-.52,.134)*3.2);
  c=c+white*(bell(p-.073,.009)*bell(y-.45,.068)*1.9);
  c=c+red*(.76*bell(u+.40,.095)*bell(y-.42,.19));
  c=c+rose*(.57*bell(u+.46,.037)*bell(y-.45,.13));
  double right=(u-.83+.07*cos(y*7.5));
  c=c+red*(1.18*bell(right,.2)*bell(y-.53,.36));
  c=c+rose*(.63*bell(right,.037)*bell(y-.56,.25));
  c=c+white*(1.54*bell(right,.011)*bell(y-.54,.145)+.94*bell(right+.044,.012)*bell(y-.50,.08));
  c=c+white*(.48*bell(u-.66,.085)*bell(y-.405,.086));
  c=c+red*(.07*bell(u-.30,.135)*bell(y-.39,.25));
  c=c+fire*(2.34*bell(m-.942,.037)*(.3+.7*sq(sin(8*y+u))));
  c=c+white*(1.6*bell(m-.96,.011)*bell(y-.73,.12));
  c=c+red*(1.6*bell(N.z-.21,.085)+.47*bell(N.z-.47,.09)*bell(h-.15,.09));
  c=c+rose*(1.7*bell(N.z-.146,.035)*bell(y-.28,.13));
  c=c+white*(4.1*bell(u+.56,.032)*bell(y-.54,.008)+.27*bell(u+.57,.092)*bell(y-.54,.056));
  c=c+red*(.11*bell(u+.15,.22)*bell(y-.22,.27));
  c=c+rose*(bell(u+.63,.24)*bell(y-.09,.12)*1.6+3.4*bell(y,.03));
  // Pinpoint reflections on small inclusions.
  double g=noise(x*87,y*44);
  c=c+rose*(smooth((g-.83)*7)*(.12+1.1*caustic)*bell(y-.7,.19));
  return c;
}
double radius(double y){
  double v=sat(y);
  return pow(v,.94)*sqrt(1.-v)*.898*(1.-.31*sq(1-v));
}
double slope(double y){return (radius(y+.00001)-radius(y-.00001))/.00002;}
V paint(double x,double y){
  double r=hypot(x,(y-.765)*5.38);
  double tex=cloud(x*2.4+5,y*3);
  double haze=bell(x-.13,.69)*bell(y-.55,.35);
  V base=V{.0016,.00125,.00162}+red*(haze*(.004+tex*tex*.063)+.025*bell(x+.09,.34)*bell(y-.66,.42));
  double v=(y-.093)/.59;
  double w=radius(v)*.59;
  if(w>0 && abs(x)<w) return glass(x,v,w,slope(v),1.);
  struct Bead{double x,y,s;};
  const Bead beads[]={{-.282,.368,.019},{.337,.531,.015},{.245,.246,.008},{-.423,.508,.010},{.42,.44,.005},{-.21,.212,.004},{-.305,.572,.004}};
  for(auto &b:beads){
    double q=(x-b.x)/b.s,p=(y-b.y)/b.s,h=q*q+p*p;
    if(h<1){
      double z=sqrt(1-h);
      return wine*(.09+.83*h)+red*(.96*bell(p-.55,.3)+1.4*bell(z-.26,.21))+white*(3*bell(q+.44,.21)*bell(p+.61,.12)+.68*bell(q-.73,.08)*bell(p,.37));
    }
    if(h<15)base=base+red*(.066*exp(-.34*h));
  }
  double halo=hypot(x,(y-.53)*.86);
  base=base+red*(.051*bell(halo-.216,.076)+.085*bell(x,.25)*bell(y-.65,.21));
  if(y>.4){
    // Ripple normals are derived from overlapping circular wave packets.
    double twist=(noise(4*x,55*y)-.5)*.012+(noise(27*x,186*y)-.5)*.0037;
    double d=r+twist+.0021*sin(x*34+y*98);
    double th=atan2((y-.765)*5.38,x);
    double slope=sin(d*27.-1.35+.63*sin(d*11))*.68+.29*sin(d*54-1.35)+.17*sin(d*96+.55*sin(th*6));
    slope+=.12*(tex-.45)+.041*(noise(x*93,y*415)-.5);
    slope*=exp(-.73*r)*smooth(r/.13);
    double l=slope*sin(th), b=slope*cos(th);
    double light=bell(l+.14,.10)*(.48+.52*sq(cos(3.3*th+d*3.)));
    double sc=bell(l+.125,.019)+.77*bell(l-.23,.019);
    double ca=bell(b-.11,.036);
    double fall=bell(r,.86)*(.26+.88*sq(sin(2.*th+.4*d))+.41*sq(cos(d*11)));
    V surf=V{.001,.00072,.0011}+red*((.005+.42*light+.43*sc+.16*ca)*fall);
    surf=surf+fire*(1.7*sc*fall*bell(x+.32,.28)*bell(d-.45,.37));
    surf=surf+rose*(1.87*pow(light,3.)*bell(x-.33,.14)*fall+1.1*pow(sc,3.)*bell(x+.24,.13)*fall);
    surf=surf+red*(.46*bell(d-.22,.028)+.36*bell(d-.226,.009)+.010*bell(x,.45));
    surf=surf+fire*(1.28*bell(d-.225,.006)*bell(y-.788,.019));
    double ref=x-.054*sin(r*55)*sin(th)+.095*b;
    surf=surf+red*(bell(ref,.077)*(.31+1.28*light)*smooth((y-.692)*10)*bell(r,.97));
    surf=surf+rose*(bell(ref,.04)*bell(l+.035,.035)*bell(y-.786,.029));
    double f=smooth((y-.421)*4.1)*(.80+.20*bell(y-.71,.045));
    base=base*(1-f)+surf*f;
  }
  base=base+red*(.11*bell(x,.325)*bell(y-.716,.060));
  base=base+red*(.04*bell(y-.59,.043)*bell(x-.17,.58));
  return base;
}
int main(int argc,char**argv){
  int H=argc>1?atoi(argv[1]):520,W=H*3,aa=argc>2?atoi(argv[2]):2;
  vector<unsigned char> pixels(W*H*3);
  int N=min(10u,max(1u,thread::hardware_concurrency()));
  vector<thread> jobs;
  for(int k=0;k<N;k++)jobs.emplace_back([&,k]{
    for(int j=k;j<H;j+=N)for(int i=0;i<W;i++){
      V sum{};for(int a=0;a<aa;a++) for(int b=0;b<aa;b++){
        double x=(i+(a+.5)/aa)/H-1.5,y=(j+(b+.5)/aa)/H;
        sum=sum+paint(x,y);
      }
      double grain=(rnd(i,j)-.5)*5;
      int offset=3*(j*W+i);
      for(double f:{sum.x,sum.y,sum.z}){
        double lin=f/(aa*aa);
        double gamma=pow(1-exp(-lin*1.25),.465);
        pixels[offset++]=clamp(255*gamma+grain,0.,255.);
      }
    }
  });
  for(auto&job:jobs)job.join();
  printf("P6\n%d %d\n255\n",W,H);
  fwrite(pixels.data(),1,pixels.size(),stdout);
}
