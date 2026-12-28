#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import "TVHelperHTTP.h"
#import "TVHelperProxy.h"
#import <string.h>

static void TVAppendLE16(NSMutableData *data, uint16_t v) {
    uint8_t b[2] = { (uint8_t)(v & 0xFF), (uint8_t)((v >> 8) & 0xFF) };
    [data appendBytes:b length:2];
}
static void TVAppendLE32(NSMutableData *data, uint32_t v) {
    uint8_t b[4] = { (uint8_t)(v & 0xFF), (uint8_t)((v >> 8) & 0xFF), (uint8_t)((v >> 16) & 0xFF), (uint8_t)((v >> 24) & 0xFF) };
    [data appendBytes:b length:4];
}

static NSData *TVSilentWAVData(void) {
    uint32_t sampleRate = 8000;
    uint32_t dataSize = sampleRate; // 8-bit mono, one second of 0x80 silence
    NSMutableData *wav = [NSMutableData data];
    [wav appendBytes:"RIFF" length:4]; TVAppendLE32(wav, 36 + dataSize); [wav appendBytes:"WAVE" length:4];
    [wav appendBytes:"fmt " length:4]; TVAppendLE32(wav, 16); TVAppendLE16(wav, 1); TVAppendLE16(wav, 1);
    TVAppendLE32(wav, sampleRate); TVAppendLE32(wav, sampleRate); TVAppendLE16(wav, 1); TVAppendLE16(wav, 8);
    [wav appendBytes:"data" length:4]; TVAppendLE32(wav, dataSize);
    NSMutableData *samples = [NSMutableData dataWithLength:dataSize];
    memset(samples.mutableBytes, 0x80, dataSize);
    [wav appendData:samples];
    return wav;
}

@interface TVHelperAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) AVAudioPlayer *audioPlayer;
@property (nonatomic, strong) UILabel *statusLabel;
@end

@implementation TVHelperAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor colorWithRed:0.05 green:0.07 blue:0.10 alpha:1.0];
    UILabel *title = [[UILabel alloc] init];
    title.text = @"TrollVPN Helper";
    title.textColor = UIColor.whiteColor;
    title.font = [UIFont boldSystemFontOfSize:26];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [root.view addSubview:title];
    UILabel *status = [[UILabel alloc] init];
    status.text = @"后台内核已就绪\n本页会自动返回 Telegram";
    status.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    status.font = [UIFont systemFontOfSize:15];
    status.numberOfLines = 0;
    status.textAlignment = NSTextAlignmentCenter;
    status.translatesAutoresizingMaskIntoConstraints = NO;
    [root.view addSubview:status];
    self.statusLabel = status;
    [NSLayoutConstraint activateConstraints:@[
        [title.centerXAnchor constraintEqualToAnchor:root.view.centerXAnchor],
        [title.centerYAnchor constraintEqualToAnchor:root.view.centerYAnchor constant:-28],
        [status.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:14],
        [status.centerXAnchor constraintEqualToAnchor:root.view.centerXAnchor],
        [status.widthAnchor constraintEqualToAnchor:root.view.widthAnchor constant:-48],
    ]];
    self.window.rootViewController = root;
    [self.window makeKeyAndVisible];

    if (![[TVHelperHTTP shared] startOnPort:18999]) {
        status.text = @"127.0.0.1:18999 端口占用\n请关闭旧 Helper 后重开";
    }
    [self startKeepAlive];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self returnToTelegram]; });
    return YES;
}

- (void)startKeepAlive {
    @try {
        AVAudioSession *session = [AVAudioSession sharedInstance];
        [session setCategory:AVAudioSessionCategoryPlayback withOptions:AVAudioSessionCategoryOptionMixWithOthers error:nil];
        [session setActive:YES error:nil];
        self.audioPlayer = [[AVAudioPlayer alloc] initWithData:TVSilentWAVData() error:nil];
        self.audioPlayer.numberOfLoops = -1;
        self.audioPlayer.volume = 0.0;
        [self.audioPlayer prepareToPlay];
        [self.audioPlayer play];
        NSLog(@"[TrollVPNHelper] silent audio keepalive playing=%d", self.audioPlayer.playing ? 1 : 0);
    } @catch (NSException *exception) {
        NSLog(@"[TrollVPNHelper] keepalive exception=%@", exception);
    }
}

- (void)returnToTelegram {
    NSURL *url = [NSURL URLWithString:@"tg://"];
    if ([UIApplication.sharedApplication canOpenURL:url]) {
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success) {
            NSLog(@"[TrollVPNHelper] return-to-Telegram success=%d", success ? 1 : 0);
        }];
    }
}

- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    NSLog(@"[TrollVPNHelper] opened via URL %@", url.absoluteString);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self returnToTelegram]; });
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    NSLog(@"[TrollVPNHelper] entered background; HTTP 18999 active=%d proxy=%d", [TVHelperHTTP shared] != nil, [TVHelperProxy shared].isRunning);
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([TVHelperAppDelegate class]));
    }
}
