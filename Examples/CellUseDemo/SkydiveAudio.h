#import <WebRTC/RTCAudioDevice.h>

// The session owner explicitly starts and stops the physical microphone.
// WebRTC negotiation alone must never turn it on.
@interface SkydiveAudio : NSObject <RTCAudioDevice>
- (BOOL)startCapture;
- (void)stopCapture;
@property(nonatomic,readonly) uint64_t waveformSnapshot;
@property(nonatomic,readonly) uint64_t playbackSnapshot;
@property(nonatomic) BOOL captioning;
@property(nonatomic) BOOL voiceMuted;
- (NSUInteger)readCaptionSamples:(int16_t * _Nonnull)outSamples capacity:(NSUInteger)capacity
    NS_SWIFT_NAME(readCaptionSamples(_:capacity:));
@property(nonatomic,readonly) NSUInteger inputFrames;
@property(nonatomic,readonly) NSUInteger deliveredFrames;
@property(nonatomic,readonly) BOOL hasSignal;
@property(nonatomic,readonly) int32_t lastStatus;
@end
