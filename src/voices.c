#include <stdlib.h>
#include "../vendor/c-api.h"
#include <stdio.h>
#include "Refine.inc"
#include "Consensus.inc"
static int32_t progress(int32_t n,int32_t total,void *ctx){
    if(total>0){ printf("p %d\n",48*n/total); fflush(stdout); }
    return 0;
}
int main(int argc,char **argv){
    if(argc!=5)return 1;
    const SherpaOnnxWave *w=SherpaOnnxReadWave(argv[1]);
    if(!w || w->sample_rate!=16000 || w->num_samples<16000)return 2;
    SherpaOnnxOfflineSpeakerDiarizationConfig config={0};
    config.segmentation.pyannote.model=argv[2];
    config.embedding.model=argv[3];
    config.embedding.num_threads=config.segmentation.num_threads=2;
    config.clustering.num_clusters=atoi(argv[4]);
    config.clustering.threshold=.55;
    config.min_duration_on=.12;
    config.min_duration_off=.10;
    const SherpaOnnxOfflineSpeakerDiarization *sd=SherpaOnnxCreateOfflineSpeakerDiarization(&config);
    if(!sd)return 3;
    const SherpaOnnxOfflineSpeakerDiarizationResult *r=SherpaOnnxOfflineSpeakerDiarizationProcessWithCallback(sd,w->samples,w->num_samples,progress,NULL);
    if(!r)return 4;
    int n=SherpaOnnxOfflineSpeakerDiarizationResultGetNumSegments(r);
    const SherpaOnnxOfflineSpeakerDiarizationSegment *s=SherpaOnnxOfflineSpeakerDiarizationResultSortByStartTime(r);
    if(!(config.clustering.num_clusters<1 && consensus(w,s,n,&config.embedding)) && !refine(w,s,n,SherpaOnnxOfflineSpeakerDiarizationResultGetNumSpeakers(r),&config.embedding))
    for(int i=0;s && i<n;i++)printf("s %d %d %d\n",(int)(1000*s[i].start),(int)(1000*s[i].end),s[i].speaker);
    SherpaOnnxOfflineSpeakerDiarizationDestroySegment(s);
    SherpaOnnxOfflineSpeakerDiarizationDestroyResult(r);
    SherpaOnnxDestroyOfflineSpeakerDiarization(sd);
    SherpaOnnxFreeWave(w);
    return n?0:5;
}
