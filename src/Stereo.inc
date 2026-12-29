// Analyze the selected range only. Never change the master or exported audio.
// Per 85 ms block, tag a delayed, weaker copy only when waveforms agree.
typedef struct { float l,r; int bleed,lag;float scale; } GCWindow;
static GCWindow measurePair(const float *x,int n,double hz){
    float power[2]={0};
    for(int i=0;i<2*n;i++)power[i%2]+=x[i]*x[i];
    GCWindow w={sqrtf(power[0]/n),sqrtf(power[1]/n),0};
    int weak=power[0]<power[1]?0:1;
    if(n<512 || power[weak]<1e-10 || power[weak]>.32*power[1-weak])return w;
    int delay=MIN(n/4,(int)(hz*.012));
    double best=.56;
    for(int k=0;k<=delay;k++){
        double a=0,b=0,c=0;
        for(int i=delay;i<n;i+=8){
            float u=x[2*i+weak],v=x[2*(i-k)+1-weak];
            a+=u*u;b+=v*v;c+=u*v;
        }
        if(c*c>best*a*b && a>1e-9 && b>1e-9){
            best=c*c/(a*b);w.bleed=weak+1;w.lag=k;w.scale=c/b;
        }
    }
    return w;
}
// Skip duplicate-mono inputs rather than printing each sentence twice.
static BOOL distinctMics(NSURL *url,double start,double duration){
    AVAudioFile *f=[[AVAudioFile alloc] initForReading:url error:nil];
    if(f.processingFormat.channelCount!=2)return NO;
    AVAudioPCMBuffer *buf=[[AVAudioPCMBuffer alloc] initWithPCMFormat:f.processingFormat frameCapacity:4096];
    double hz=f.processingFormat.sampleRate;
    f.framePosition=llround(start*hz);
    for(int64_t n=llround(duration*hz);n>0;n-=buf.frameLength){
        if(![f readIntoBuffer:buf frameCount:MIN(4096,n) error:nil] || !buf.frameLength)break;
        float *const *pcm=buf.floatChannelData;
        for(int i=0;i<buf.frameLength;i++)if(fabsf(pcm[0][i]-pcm[1][i])>.0005)return YES;
    }
    return NO;
}
static NSArray *mergePair(NSArray *left,NSArray *right,NSData *data){
    const GCWindow *w=data.bytes;
    NSInteger n=data.length/sizeof(GCWindow);
    NSMutableArray *channels[]={[NSMutableArray array],[NSMutableArray array]};
    for(int ch=0;ch<2;ch++){
        for(NSDictionary *word in (ch?right:left)){
            NSInteger a=[word[@"start"] integerValue],b=[word[@"end"] integerValue];
            int count=0,leak=0,overlap=0;
            for(NSInteger j=MAX(0,a*48/4096);j<n && j*4096<b*48;j++){
                count++;leak+=w[j].bleed==ch+1;
                overlap+=!w[j].bleed && MIN(w[j].l,w[j].r)>.002 && MIN(w[j].l,w[j].r)>.32*MAX(w[j].l,w[j].r);
            }
            if(leak*2>count){
                BOOL duplicate=NO;
                for(NSDictionary *other in (ch?left:right)){
                    NSInteger delta=[other[@"start"] integerValue]-a;
                    if(delta>350)break;
                    if(labs(delta)<=350 && [other[@"text"] caseInsensitiveCompare:word[@"text"]]==NSOrderedSame){duplicate=YES;break;}
                }
                if(duplicate)continue;
            }
            NSMutableDictionary *copy=[word mutableCopy];
            if(overlap>=2 && overlap*3>=count){copy[@"overlap"]=@YES;copy[@"check"]=@YES;}
            [channels[ch] addObject:copy];
        }
    }
    return [passages(channels[0]) arrayByAddingObjectsFromArray:passages(channels[1])];
}
