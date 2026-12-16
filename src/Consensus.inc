// Only auto mode uses these recording-local prototypes. Treat a short change
// in acoustics as weak evidence until it recurs or persists.
typedef struct {int key,hits,turns;float seconds;float *ref;} Profile;
static int byDuration(const void *a,const void *b){
    float x=((const Profile *)a)->seconds,y=((const Profile *)b)->seconds;
    return (x<y)-(x>y);
}
static int consensus(const SherpaOnnxWave *w,const Turn *s,int n,const SherpaOnnxSpeakerEmbeddingExtractorConfig *cfg){
    if(!s||n<1)return 0;
    const Extractor *e=SherpaOnnxCreateSpeakerEmbeddingExtractor(cfg);
    if(!e)return 0;
    int d=SherpaOnnxSpeakerEmbeddingExtractorDim(e),m=0,ok=0;
    Profile *p=calloc(n,sizeof(Profile));
    float *v=calloc(d,sizeof(float)),*refs=calloc((size_t)n*d,sizeof(float));
    int *group=calloc(n,sizeof(int));
    if(!p||!v||!refs||!group||d<=0)goto done;
    for(int i=0;i<n;i++){
        int j=0;while(j<m && p[j].key!=s[i].speaker)j++;
        if(j==m){p[j].key=s[i].speaker;p[j].ref=refs+d*j;m++;}
        float span=s[i].end-s[i].start;
        p[j].seconds+=span;
        if(span>=.85)p[j].turns++;
        if(span<.85||p[j].hits>=10)continue;
        if(sampleVoice(e,w,s[i].start,fminf(s[i].end,s[i].start+5),v,d)){
            for(int h=0;h<d;h++)p[j].ref[h]+=v[h];
            p[j].hits++;
        }
    }
    qsort(p,m,sizeof(Profile),byDuration);
    for(int i=0;i<m;i++)unit(p[i].ref,d);
    int leaders[8],k=0;
    for(int i=0;i<m;i++){
        float best=-2;int target=0;
        for(int j=0;j<k;j++){
            float score=similarity(p[i].ref,p[leaders[j]].ref,d);
            if(score>best){best=score;target=j;}
        }
        int support=(p[i].turns>=2 && p[i].seconds>=6)||p[i].seconds>=12;
#ifdef GC_DIAGNOSTICS
        if(i<20)fprintf(stderr,"%d %.1f %d %.3f %d\n",p[i].key,p[i].seconds,p[i].turns,best,target);
#endif
        if(!k||(support && p[i].hits && k<8 && best<.42f)){target=k;leaders[k++]=i;}
        group[i]=target;
    }
    for(int i=0;i<n;i++){
        int j=0;while(j<m && p[j].key!=s[i].speaker)j++;
        if(j>=m)continue;
        int id=group[j];
        if(!p[j].hits && i>0)for(int h=0;h<m;h++)if(p[h].key==s[i-1].speaker){id=group[h];break;}
        printf("s %d %d %d\n",(int)lroundf(1000*s[i].start),(int)lroundf(1000*s[i].end),id);
    }
    ok=1;
done:
    free(group);free(refs);free(v);free(p);SherpaOnnxDestroySpeakerEmbeddingExtractor(e);return ok;
}
