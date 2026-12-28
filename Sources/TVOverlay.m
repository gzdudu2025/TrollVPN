#import "TVOverlay.h"
#import "TVSubscription.h"
#import "TVVPNCore.h"

#import <UIKit/UIKit.h>

static NSString *TVTrimString(NSString *string) {
    return [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@interface TVPassthroughWindow : UIWindow
@end

@implementation TVPassthroughWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self.rootViewController.view) return nil;
    return hit;
}

@end

@interface TVRootViewController : UIViewController <UITextFieldDelegate>
@property (nonatomic, assign) NSInteger mode; // 1 onboarding, 2 picker
@property (nonatomic, strong) UIView *dock;
@property (nonatomic, strong) UIButton *selectButton;
@property (nonatomic, strong) UIButton *offButton;
@property (nonatomic, strong) NSLayoutConstraint *dockCenterY;
@property (nonatomic, strong) UIView *dimView;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIStackView *cardStack;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UILabel *feedbackLabel;
@property (nonatomic, strong) UITextField *urlField;
@property (nonatomic, strong) UIButton *primaryButton;
@property (nonatomic, strong) UIButton *secondaryButton;
@property (nonatomic, strong) UIScrollView *linesScroll;
@property (nonatomic, strong) UIStackView *linesStack;
@property (nonatomic, strong) NSLayoutConstraint *linesHeight;
@property (nonatomic, strong) NSMutableArray<UIButton *> *lineButtons;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *lineStates;
@property (nonatomic, assign) NSInteger connectionState; // 1 connecting, 2 success, 3 unavailable
@property (nonatomic, copy) NSString *connectingLine;
@property (nonatomic, assign) NSUInteger connectGeneration;
@end

@implementation TVRootViewController

- (UIFont *)font:(CGFloat)size weight:(UIFontWeight)weight {
    return [UIFont systemFontOfSize:size weight:weight];
}

- (UIButton *)filledButton:(NSString *)title {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [self font:16 weight:UIFontWeightSemibold];
    button.backgroundColor = UIColor.systemBlueColor;
    button.layer.cornerRadius = 11.0;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.heightAnchor constraintEqualToConstant:44.0].active = YES;
    return button;
}

- (UIButton *)plainButton:(NSString *)title {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateNormal];
    button.titleLabel.font = [self font:15 weight:UIFontWeightMedium];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.heightAnchor constraintEqualToConstant:38.0].active = YES;
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    // Floating dock: always visible while the panel is hidden.
    self.dock = [[UIView alloc] init];
    self.dock.translatesAutoresizingMaskIntoConstraints = NO;
    self.dock.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.88];
    self.dock.layer.cornerRadius = 23.0;
    self.dock.layer.shadowColor = UIColor.blackColor.CGColor;
    self.dock.layer.shadowOpacity = 0.25;
    self.dock.layer.shadowRadius = 8.0;
    self.dock.layer.shadowOffset = CGSizeMake(0.0, 3.0);
    [self.view addSubview:self.dock];

    self.selectButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.selectButton setTitle:@"选择线路" forState:UIControlStateNormal];
    [self.selectButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.selectButton.titleLabel.font = [self font:13 weight:UIFontWeightSemibold];
    self.selectButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.selectButton addTarget:self action:@selector(selectButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.dock addSubview:self.selectButton];

    UIView *separator = [[UIView alloc] init];
    separator.translatesAutoresizingMaskIntoConstraints = NO;
    separator.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
    [self.dock addSubview:separator];

    self.offButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.offButton setTitle:@"关掉 VPN" forState:UIControlStateNormal];
    [self.offButton setTitleColor:[UIColor colorWithRed:1.0 green:0.42 blue:0.42 alpha:1.0] forState:UIControlStateNormal];
    self.offButton.titleLabel.font = [self font:13 weight:UIFontWeightSemibold];
    self.offButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.offButton addTarget:self action:@selector(offButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.dock addSubview:self.offButton];

    [NSLayoutConstraint activateConstraints:@[
        [self.dock.widthAnchor constraintEqualToConstant:104.0],
        [self.dock.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-8.0],
        [self.selectButton.topAnchor constraintEqualToAnchor:self.dock.topAnchor constant:6.0],
        [self.selectButton.leadingAnchor constraintEqualToAnchor:self.dock.leadingAnchor constant:4.0],
        [self.selectButton.trailingAnchor constraintEqualToAnchor:self.dock.trailingAnchor constant:-4.0],
        [self.selectButton.heightAnchor constraintEqualToConstant:36.0],
        [separator.topAnchor constraintEqualToAnchor:self.selectButton.bottomAnchor constant:2.0],
        [separator.leadingAnchor constraintEqualToAnchor:self.dock.leadingAnchor constant:12.0],
        [separator.trailingAnchor constraintEqualToAnchor:self.dock.trailingAnchor constant:-12.0],
        [separator.heightAnchor constraintEqualToConstant:1.0],
        [self.offButton.topAnchor constraintEqualToAnchor:separator.bottomAnchor constant:2.0],
        [self.offButton.leadingAnchor constraintEqualToAnchor:self.dock.leadingAnchor constant:4.0],
        [self.offButton.trailingAnchor constraintEqualToAnchor:self.dock.trailingAnchor constant:-4.0],
        [self.offButton.heightAnchor constraintEqualToConstant:36.0],
        [self.offButton.bottomAnchor constraintEqualToAnchor:self.dock.bottomAnchor constant:-6.0],
    ]];
    self.dockCenterY = [self.dock.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:-60.0];
    self.dockCenterY.active = YES;

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dockPanned:)];
    [self.dock addGestureRecognizer:pan];

    self.dimView = [[UIView alloc] initWithFrame:CGRectZero];
    self.dimView.translatesAutoresizingMaskIntoConstraints = NO;
    self.dimView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.48];
    self.dimView.hidden = YES;
    [self.view addSubview:self.dimView];
    [NSLayoutConstraint activateConstraints:@[
        [self.dimView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.dimView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.dimView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.dimView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    self.cardView = [[UIView alloc] initWithFrame:CGRectZero];
    self.cardView.translatesAutoresizingMaskIntoConstraints = NO;
    self.cardView.backgroundColor = UIColor.systemBackgroundColor;
    self.cardView.layer.cornerRadius = 18.0;
    self.cardView.layer.shadowColor = UIColor.blackColor.CGColor;
    self.cardView.layer.shadowOpacity = 0.25;
    self.cardView.layer.shadowRadius = 18.0;
    self.cardView.layer.shadowOffset = CGSizeMake(0.0, 6.0);
    self.cardView.hidden = YES;
    [self.view addSubview:self.cardView];

    self.cardStack = [[UIStackView alloc] init];
    self.cardStack.axis = UILayoutConstraintAxisVertical;
    self.cardStack.alignment = UIStackViewAlignmentFill;
    self.cardStack.spacing = 10.0;
    self.cardStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.cardView addSubview:self.cardStack];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.font = [self font:19 weight:UIFontWeightBold];
    self.titleLabel.textColor = UIColor.labelColor;
    self.titleLabel.numberOfLines = 0;
    [self.cardStack addArrangedSubview:self.titleLabel];

    self.subtitleLabel = [[UILabel alloc] init];
    self.subtitleLabel.font = [self font:13 weight:UIFontWeightRegular];
    self.subtitleLabel.textColor = UIColor.secondaryLabelColor;
    self.subtitleLabel.numberOfLines = 0;
    [self.cardStack addArrangedSubview:self.subtitleLabel];

    self.urlField = [[UITextField alloc] init];
    self.urlField.translatesAutoresizingMaskIntoConstraints = NO;
    self.urlField.borderStyle = UITextBorderStyleRoundedRect;
    self.urlField.backgroundColor = UIColor.secondarySystemBackgroundColor;
    self.urlField.font = [self font:13 weight:UIFontWeightRegular];
    self.urlField.placeholder = @"https:// 魔戒订阅地址";
    self.urlField.keyboardType = UIKeyboardTypeURL;
    self.urlField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.urlField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.urlField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.urlField.returnKeyType = UIReturnKeyGo;
    self.urlField.delegate = self;
    [self.urlField.heightAnchor constraintEqualToConstant:42.0].active = YES;
    [self.cardStack addArrangedSubview:self.urlField];

    self.feedbackLabel = [[UILabel alloc] init];
    self.feedbackLabel.font = [self font:12 weight:UIFontWeightRegular];
    self.feedbackLabel.textColor = UIColor.secondaryLabelColor;
    self.feedbackLabel.numberOfLines = 0;
    [self.cardStack addArrangedSubview:self.feedbackLabel];

    self.primaryButton = [self filledButton:@"导入并解析"];
    [self.primaryButton addTarget:self action:@selector(importTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.cardStack addArrangedSubview:self.primaryButton];

    self.linesScroll = [[UIScrollView alloc] init];
    self.linesScroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.linesScroll.showsVerticalScrollIndicator = YES;
    self.linesScroll.alwaysBounceVertical = YES;
    self.linesScroll.hidden = YES;
    [self.cardStack addArrangedSubview:self.linesScroll];
    self.linesHeight = [self.linesScroll.heightAnchor constraintEqualToConstant:0.0];
    self.linesHeight.active = YES;

    self.linesStack = [[UIStackView alloc] init];
    self.linesStack.axis = UILayoutConstraintAxisVertical;
    self.linesStack.alignment = UIStackViewAlignmentFill;
    self.linesStack.spacing = 8.0;
    self.linesStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.linesScroll addSubview:self.linesStack];
    [NSLayoutConstraint activateConstraints:@[
        [self.linesStack.topAnchor constraintEqualToAnchor:self.linesScroll.contentLayoutGuide.topAnchor],
        [self.linesStack.leadingAnchor constraintEqualToAnchor:self.linesScroll.frameLayoutGuide.leadingAnchor],
        [self.linesStack.trailingAnchor constraintEqualToAnchor:self.linesScroll.frameLayoutGuide.trailingAnchor],
        [self.linesStack.bottomAnchor constraintEqualToAnchor:self.linesScroll.contentLayoutGuide.bottomAnchor constant:-4.0],
    ]];

    self.secondaryButton = [self plainButton:@"稍后再说"];
    [self.secondaryButton addTarget:self action:@selector(secondaryTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.cardStack addArrangedSubview:self.secondaryButton];

    [NSLayoutConstraint activateConstraints:@[
        [self.cardView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [self.cardView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor constant:10.0],
        [self.cardView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [self.cardView.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [self.cardView.widthAnchor constraintLessThanOrEqualToConstant:380.0],
        [self.cardView.topAnchor constraintGreaterThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16.0],
        [self.cardView.bottomAnchor constraintLessThanOrEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-16.0],
        [self.cardStack.topAnchor constraintEqualToAnchor:self.cardView.topAnchor constant:18.0],
        [self.cardStack.leadingAnchor constraintEqualToAnchor:self.cardView.leadingAnchor constant:18.0],
        [self.cardStack.trailingAnchor constraintEqualToAnchor:self.cardView.trailingAnchor constant:-18.0],
        [self.cardStack.bottomAnchor constraintEqualToAnchor:self.cardView.bottomAnchor constant:-16.0],
    ]];

    [self hidePanel];
}

- (void)updateDockAppearance {
    TVVPNCore *core = [TVVPNCore shared];
    if (core.isRunning) {
        self.dock.backgroundColor = [UIColor colorWithRed:0.08 green:0.48 blue:0.28 alpha:0.94];
        NSString *line = core.activeLine;
        if (line.length > 8) line = [[line substringToIndex:7] stringByAppendingString:@"…"];
        [self.selectButton setTitle:line.length > 0 ? line : @"选择线路" forState:UIControlStateNormal];
    } else {
        self.dock.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.88];
        [self.selectButton setTitle:@"选择线路" forState:UIControlStateNormal];
    }
}

- (void)restoreHostKeyWindow {
    UIWindow *overlayWindow = self.view.window;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window == overlayWindow || window.hidden) continue;
        if (window.windowLevel <= UIWindowLevelNormal + 1.0) {
            [window makeKeyWindow];
            break;
        }
    }
}

- (void)clearLinesStack {
    for (UIView *view in self.linesStack.arrangedSubviews) {
        [self.linesStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
}

- (void)rebuildLinesStackWithLines:(NSArray<NSString *> *)lines {
    [self clearLinesStack];
    self.lineButtons = [NSMutableArray array];
    if (self.lineStates == nil) self.lineStates = [NSMutableDictionary dictionary];
    NSString *selected = [TVSubscription selectedLine];
    for (NSUInteger index = 0; index < lines.count; index++) {
        NSString *line = lines[index];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        NSNumber *cached = self.lineStates[line];
        NSString *dot = cached == nil ? @"⚪" : (cached.integerValue == 1 ? @"🟢" : @"🔴");
        [button setTitle:[NSString stringWithFormat:@"%@ %@", dot, line] forState:UIControlStateNormal];
        [button setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        button.titleLabel.font = [self font:14 weight:UIFontWeightMedium];
        button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        button.contentEdgeInsets = UIEdgeInsetsMake(0.0, 12.0, 0.0, 12.0);
        button.backgroundColor = UIColor.secondarySystemFillColor;
        button.layer.cornerRadius = 10.0;
        button.tag = (NSInteger)index;
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [button.heightAnchor constraintEqualToConstant:42.0].active = YES;
        if (selected != nil && [line isEqualToString:selected]) {
            button.backgroundColor = [UIColor.systemBlueColor colorWithAlphaComponent:0.16];
            [button setTitleColor:UIColor.systemBlueColor forState:UIControlStateNormal];
        }
        [button addTarget:self action:@selector(lineTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.linesStack addArrangedSubview:button];
        [self.lineButtons addObject:button];
    }
}

- (void)setLineState:(NSInteger)state forName:(NSString *)line {
    if (line.length == 0) return;
    self.lineStates[line] = @(state);
    NSArray<NSString *> *lines = [TVSubscription lines];
    for (NSUInteger i = 0; i < lines.count && i < self.lineButtons.count; i++) {
        if (![lines[i] isEqualToString:line]) continue;
        NSString *dot = state == 1 ? @"🟢" : @"🔴";
        [self.lineButtons[i] setTitle:[NSString stringWithFormat:@"%@ %@", dot, line] forState:UIControlStateNormal];
    }
}

- (void)probeLines:(NSArray<NSString *> *)lines {
    for (NSString *line in lines) {
        if (self.lineStates[line] != nil) continue;
        __weak typeof(self) weakSelf = self;
        [TVVPNCore probeLineNamed:line completion:^(BOOL reachable) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return;
            [strongSelf setLineState:reachable ? 1 : -1 forName:line];
        }];
    }
}

- (void)showOnboarding {
    self.mode = 1;
    self.connectionState = 0;
    self.connectGeneration += 1;
    self.linesScroll.userInteractionEnabled = YES;
    self.secondaryButton.enabled = YES;
    self.titleLabel.textColor = UIColor.labelColor;
    [self.view.window makeKeyWindow];
    self.titleLabel.text = @"首次使用 · 导入魔戒配置";
    self.subtitleLabel.text = @"粘贴魔戒订阅地址，插件读取并解析全部线路，保存在当前 App 内。";
    self.feedbackLabel.text = @"";
    self.urlField.hidden = NO;
    self.urlField.text = [TVSubscription subscriptionURL] ?: @"";
    self.primaryButton.hidden = NO;
    [self.primaryButton setTitle:@"导入并解析" forState:UIControlStateNormal];
    self.primaryButton.enabled = YES;
    [self.secondaryButton setTitle:@"稍后再说" forState:UIControlStateNormal];
    [self clearLinesStack];
    self.linesScroll.hidden = YES;
    self.linesHeight.constant = 0.0;
    self.cardView.hidden = NO;
    self.dimView.hidden = NO;
    self.dock.hidden = YES;
    [self.view bringSubviewToFront:self.dimView];
    [self.view bringSubviewToFront:self.cardView];
}

- (void)showPicker {
    NSArray<NSString *> *lines = [TVSubscription lines];
    self.mode = 2;
    self.connectionState = 0;
    self.connectGeneration += 1;
    self.linesScroll.userInteractionEnabled = YES;
    self.secondaryButton.enabled = YES;
    self.titleLabel.textColor = UIColor.labelColor;
    [self.view.window makeKeyWindow];
    self.titleLabel.text = @"选择线路";
    self.subtitleLabel.text = [NSString stringWithFormat:@"魔戒配置 · 共 %lu 条线路 · 点选一条开始使用", (unsigned long)lines.count];
    NSString *selected = [TVSubscription selectedLine];
    self.feedbackLabel.text = selected.length > 0 ? [@"上次使用：" stringByAppendingString:selected] : @"当前待选择线路";
    self.urlField.hidden = YES;
    [self.urlField resignFirstResponder];
    self.primaryButton.hidden = YES;
    [self.secondaryButton setTitle:@"稍后连接" forState:UIControlStateNormal];
    [self rebuildLinesStackWithLines:lines];
    self.linesScroll.hidden = NO;
    CGFloat height = MIN(300.0, MAX(48.0, lines.count * 50.0));
    self.linesHeight.constant = height;
    self.cardView.hidden = NO;
    self.dimView.hidden = NO;
    self.dock.hidden = YES;
    [self.view bringSubviewToFront:self.dimView];
    [self.view bringSubviewToFront:self.cardView];
    [self probeLines:lines];
}

- (void)hidePanel {
    self.mode = 0;
    self.connectGeneration += 1;
    self.linesScroll.userInteractionEnabled = YES;
    self.secondaryButton.enabled = YES;
    self.cardView.hidden = YES;
    self.dimView.hidden = YES;
    self.dock.hidden = NO;
    [self.urlField resignFirstResponder];
    [self restoreHostKeyWindow];
    [self updateDockAppearance];
}

- (void)showLaunchPanel {
    if (![TVSubscription hasOnboarded] || [TVSubscription lines].count == 0) {
        [self showOnboarding];
    } else {
        [self showPicker];
    }
}

- (void)importTapped {
    [self.urlField resignFirstResponder];
    NSString *URLString = TVTrimString(self.urlField.text ?: @"");
    if (URLString.length == 0) {
        self.feedbackLabel.text = @"先粘贴魔戒订阅地址";
        return;
    }
    self.primaryButton.enabled = NO;
    self.feedbackLabel.text = @"正在拉取订阅并解析线路…";
    [self updateDockAppearance];

    __weak typeof(self) weakSelf = self;
    [TVSubscription fetchSubscription:URLString completion:^(NSArray<NSString *> *lines, NSString *errorMessage) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        strongSelf.primaryButton.enabled = YES;
        if (lines.count == 0) {
            strongSelf.feedbackLabel.text = errorMessage ?: @"解析到 0 条线路";
            return;
        }
        [TVSubscription setSubscriptionURL:URLString];
        [TVSubscription setLines:lines];
        [TVSubscription setOnboarded:YES];
        [strongSelf showPicker];
        strongSelf.feedbackLabel.text = [NSString stringWithFormat:@"已解析 %lu 条线路，点选一条开始使用", (unsigned long)lines.count];
    }];
}

- (void)lineTapped:(UIButton *)sender {
    if (self.connectionState == 1) return;
    if ([TVVPNCore shared].isConnecting) {
        self.feedbackLabel.text = @"上一轮连接仍在进行，请稍候";
        return;
    }
    NSArray<NSString *> *lines = [TVSubscription lines];
    if (sender.tag < 0 || (NSUInteger)sender.tag >= lines.count) return;
    NSString *line = lines[(NSUInteger)sender.tag];
    [TVSubscription setSelectedLine:line];
    self.connectingLine = line;
    self.connectionState = 1;
    NSUInteger generation = ++self.connectGeneration;
    self.linesScroll.userInteractionEnabled = NO;
    self.secondaryButton.enabled = NO;
    self.titleLabel.textColor = UIColor.labelColor;
    self.titleLabel.text = @"正在连接…";
    self.subtitleLabel.text = [NSString stringWithFormat:@"线路：%@", line];
    self.feedbackLabel.text = @"正在启动 sing-box 并验证出口…";
    __weak typeof(self) weakSelf = self;
    [[TVVPNCore shared] connectLine:line completion:^(BOOL success, NSString *message) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || generation != strongSelf.connectGeneration || ![strongSelf.connectingLine isEqualToString:line]) return;
        strongSelf.linesScroll.userInteractionEnabled = YES;
        strongSelf.secondaryButton.enabled = YES;
        if (success) {
            strongSelf.connectionState = 2;
            strongSelf.titleLabel.textColor = UIColor.systemGreenColor;
            strongSelf.titleLabel.text = @"连接成功";
            strongSelf.subtitleLabel.text = [@"已连接：" stringByAppendingString:line];
            strongSelf.feedbackLabel.text = @"现在可以正常使用当前 App";
            [strongSelf.secondaryButton setTitle:@"隐藏面板" forState:UIControlStateNormal];
        } else {
            strongSelf.connectionState = 3;
            strongSelf.titleLabel.textColor = UIColor.systemRedColor;
            strongSelf.titleLabel.text = @"连接不可用";
            strongSelf.subtitleLabel.text = message.length > 0 ? message : @"线路不可用";
            strongSelf.feedbackLabel.text = @"可换一条线路，或点下方按钮重试";
            [strongSelf.secondaryButton setTitle:@"重试" forState:UIControlStateNormal];
        }
        [strongSelf updateDockAppearance];
    }];
}

- (void)secondaryTapped {
    if (self.mode == 2 && self.connectionState == 3 && self.connectingLine.length > 0) {
        NSArray<NSString *> *lines = [TVSubscription lines];
        NSUInteger index = [lines indexOfObject:self.connectingLine];
        if (index != NSNotFound && index < self.lineButtons.count) {
            [self lineTapped:self.lineButtons[index]];
            return;
        }
    }
    [self hidePanel];
}

- (void)selectButtonTapped {
    [self showLaunchPanel];
}

- (void)offButtonTapped {
    self.connectGeneration += 1;
    self.linesScroll.userInteractionEnabled = YES;
    self.secondaryButton.enabled = YES;
    [[TVVPNCore shared] stop];
    if (self.mode == 2) [self showPicker];
    [self updateDockAppearance];
}

- (void)dockPanned:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self.view];
    CGFloat minY = -self.view.bounds.size.height * 0.5 + 120.0;
    CGFloat maxY = self.view.bounds.size.height * 0.5 - 120.0;
    CGFloat target = self.dockCenterY.constant + translation.y;
    self.dockCenterY.constant = MAX(minY, MIN(maxY, target));
    [pan setTranslation:CGPointZero inView:self.view];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    [self importTapped];
    return YES;
}

@end

@interface TVOverlay ()
@property (nonatomic, strong) TVPassthroughWindow *window;
@property (nonatomic, strong) TVRootViewController *root;
@property (nonatomic, assign) BOOL installed;
@property (nonatomic, assign) BOOL shownLaunchPanel;
@end

@implementation TVOverlay

+ (instancetype)shared {
    static TVOverlay *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[TVOverlay alloc] init];
    });
    return instance;
}

- (void)installIfNeeded {
    if (self.installed) return;
    UIWindowScene *scene = nil;
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if ([candidate isKindOfClass:UIWindowScene.class] && candidate.activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)candidate;
            break;
        }
    }
    if (scene == nil) {
        for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
            if ([candidate isKindOfClass:UIWindowScene.class]) {
                scene = (UIWindowScene *)candidate;
                break;
            }
        }
    }

    if (@available(iOS 13.0, *)) {
        if (scene != nil) {
            self.window = [[TVPassthroughWindow alloc] initWithWindowScene:scene];
        }
    }
    if (self.window == nil) {
        self.window = [[TVPassthroughWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    }
    self.window.windowLevel = UIWindowLevelAlert + 10.0;
    self.window.backgroundColor = UIColor.clearColor;
    TVRootViewController *root = [[TVRootViewController alloc] init];
    self.root = root;
    self.window.rootViewController = root;
    self.window.hidden = NO;
    self.installed = YES;
    NSLog(@"[TrollVPN] overlay installed in %@", NSBundle.mainBundle.bundleIdentifier ?: @"<nil>");
}

- (void)showLaunchPanel {
    [self installIfNeeded];
    self.shownLaunchPanel = YES;
    [self.root showLaunchPanel];
}

@end

__attribute__((constructor))
static void TVOverlayInit(void) {
    @autoreleasepool {
        [TVVPNCore prepareRuntime];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                              object:nil
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(__unused NSNotification *note) {
                TVOverlay *overlay = [TVOverlay shared];
                if (overlay.shownLaunchPanel) return;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [overlay showLaunchPanel];
                });
            }];

            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TVOverlay *overlay = [TVOverlay shared];
                if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive && !overlay.shownLaunchPanel) {
                    [overlay showLaunchPanel];
                }
            });
        });
    }
}
