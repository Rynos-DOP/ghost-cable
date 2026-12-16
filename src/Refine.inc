#include <math.h>
#include <string.h>
typedef SherpaOnnxOfflineSpeakerDiarizationSegment Turn;
typedef SherpaOnnxSpeakerEmbeddingExtractor Extractor;
static float similarity(const float *a,const float *b,int dim){
    float sum=0;for(int j=0;j<dim;j++)sum+=a[j]*b[j];return sum;
}
static void unit(float *v,int dim){
    float norm=sqrtf(similarity(v,v,dim));if(norm>0)for(int j=0;j<dim;j++)v[j]/=norm;
}
static int sampleVoice(const Extractor *e,const SherpaOnnxWave *w,float start,float end,float *v,int dim){
    int a=fmaxf(0,start*16000),z=fminf(w->num_samples,end*16000);
    if(z-a<4800)return 0;
    const SherpaOnnxOnlineStream *st=SherpaOnnxSpeakerEmbeddingExtractorCreateStream(e);
    SherpaOnnxOnlineStreamAcceptWaveform(st,16000,w->samples+a,z-a);
    SherpaOnnxOnlineStreamInputFinished(st);
    const float *vec=SherpaOnnxSpeakerEmbeddingExtractorIsReady(e,st)?SherpaOnnxSpeakerEmbeddingExtractorComputeEmbedding(e,st):NULL;
    if(vec){memcpy(v,vec,dim*sizeof(float));unit(v,dim);SherpaOnnxSpeakerEmbeddingExtractorDestroyEmbedding(vec);}
    SherpaOnnxDestroyOnlineStream(st);return vec!=NULL;
}
// Build session-only reference vectors from sustained turns and compare short windows.
static int refine(const SherpaOnnxWave *w,const Turn *s,int n,int k,const SherpaOnnxSpeakerEmbeddingExtractorConfig *cfg){
    if(k<2 || k>8 || !s)return 0;
    const Extractor *e=SherpaOnnxCreateSpeakerEmbeddingExtractor(cfg);
    if(!e)return 0;
    int d=SherpaOnnxSpeakerEmbeddingExtractorDim(e),hits[8]={0},ok=0;
    float *v=calloc(d,sizeof(float)),*refs=calloc(d*k,sizeof(float));
    if(!refs||!v)goto done;
    for(int i=0;i<n;i++){
        int id=s[i].speaker;
        if(id<0||id>=k)goto done;
        if(s[i].end-s[i].start<1.4 || hits[id]>=24)continue;
        if(sampleVoice(e,w,s[i].start,fminf(s[i].end,s[i].start+6),v,d)){
            for(int j=0;j<d;j++)refs[id*d+j]+=v[j];
            hits[id]++;
        }
    }
    for(int h=0;h<k;h++){if(!hits[h])goto done;unit(refs+h*d,d);}
    for(int i=0;i<n;i++){
        float a=s[i].start,z=s[i].end;
        int steps=fmaxf(1,roundf((z-a)/.36f));
        for(int j=0;j<steps;j++){
            float l=a+(z-a)*j/steps,r=a+(z-a)*(j+1)/steps,c=(l+r)/2;
            int id=s[i].speaker;
            if(sampleVoice(e,w,c-.39f,c+.39f,v,d)){
                float best=similarity(v,refs+id*d,d)+.055f;
                for(int h=0;h<k;h++){
                    float score=similarity(v,refs+h*d,d);
                    if(score>best){id=h;best=score;}
                }
            }
            printf("s %d %d %d\n",(int)(1000*l),(int)(1000*r),id);
        }
        if(i%5==0){printf("p %d\n",50+48*i/n);fflush(stdout);}
    }
    ok=1;
done:
    free(v);free(refs);SherpaOnnxDestroySpeakerEmbeddingExtractor(e);return ok;
}
