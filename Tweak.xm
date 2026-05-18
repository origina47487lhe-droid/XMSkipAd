// XMSkipAd.xm
// 喜马拉雅广告加速 + 悬浮按钮控制面板
// 集成：加速播放 / 自动点击 / 强制跳过 / 一键领取 / 自动模式
// 适用：iOS 16.3 + TrollStore，注入 ting.app
// ============================================================

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

// 全局状态
static BOOL g_autoMode = NO;
static BOOL g_speedUp = NO;
static BOOL g_autoClick = NO;
static BOOL g_forceSkip = NO;
static float g_speedRate = 16.0f;
static NSTimer *g_autoTimer = nil;
static UIWindow *g_floatWindow = nil;
static UIButton *g_floatBtn = nil;
static UIView *g_menuView = nil;
static BOOL g_menuVisible = NO;

// ============================================================
#pragma mark - 工具函数
// ============================================================

// 递归遍历点击所有按钮
static void FindAndClickButtons(UIView *view) {
    if (!view) return;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UIButton class]]) {
            UIButton *btn = (UIButton *)subview;
            NSString *title = [btn titleForState:UIControlStateNormal];
            NSLog(@"[XMSkipAd] 点击按钮: %@", title ?: @"无标题");
            [btn sendActionsForControlEvents:UIControlEventTouchUpInside];
            [btn sendActionsForControlEvents:UIControlEventTouchDown];
        }
        FindAndClickButtons(subview);
    }
}

// 递归查找第一个 UIButton 并点击
static UIButton *FindFirstButton(UIView *view) {
    if (!view) return nil;
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UIButton class]]) {
            return (UIButton *)subview;
        }
        UIButton *found = FindFirstButton(subview);
        if (found) return found;
    }
    return nil;
}

// 强制设置跳过属性
static void ForceSkipAd(id controller) {
    @try {
        [controller setValue:@YES forKey:@"canSkip"];
        NSLog(@"[XMSkipAd] 设置 canSkip = YES");
    } @catch (NSException *e) {}
    @try {
        [controller setValue:@(0) forKey:@"rewardedSkipTime"];
        NSLog(@"[XMSkipAd] 设置 rewardedSkipTime = 0");
    } @catch (NSException *e) {}
    @try {
        [controller setValue:@YES forKey:@"skipTimeEnable"];
        NSLog(@"[XMSkipAd] 设置 skipTimeEnable = YES");
    } @catch (NSException *e) {}
}

// 尝试触发广告关闭/完成
static void TryCloseAd(id controller) {
    NSArray *selectors = @[
        @"rewardVideoDidClose:withObject:",
        @"adDidComplete:",
        @"rewardVideoDidFinishPlaying:",
        @"onAdClose",
        @"closeAd",
        @"skipAd",
    ];
    for (NSString *selName in selectors) {
        SEL sel = NSSelectorFromString(selName);
        if ([controller respondsToSelector:sel]) {
            NSLog(@"[XMSkipAd] 调用: %@", selName);
            @try {
                [controller performSelector:sel withObject:nil withObject:nil];
            } @catch (NSException *e) {}
        }
    }
    // 尝试 dismiss
    if ([controller respondsToSelector:@selector(dismissViewControllerAnimated:completion:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [controller dismissViewControllerAnimated:YES completion:nil];
        });
    }
}

// ============================================================
#pragma mark - 加速播放 Hook
// ============================================================

%hook AVPlayer
- (void)setRate:(float)rate {
    if (g_speedUp) {
        NSLog(@"[XMSkipAd] AVPlayer.setRate 强制 %.0f", g_speedRate);
        %orig(g_speedRate);
    } else {
        %orig(rate);
    }
}
- (float)rate {
    if (g_speedUp) return g_speedRate;
    return %orig;
}
%end

%hook AVAudioPlayer
- (void)setRate:(float)rate {
    if (g_speedUp) {
        %orig(g_speedRate);
    } else {
        %orig(rate);
    }
}
- (float)rate {
    if (g_speedUp) return g_speedRate;
    return %orig;
}
%end

// Hook XMIAdVideoPlayer
%hook XMIAdVideoPlayer
- (void)play {
    %orig;
    if (g_speedUp) {
        @try {
            id player = [self valueForKey:@"player"];
            if (player && [player isKindOfClass:[AVPlayer class]]) {
                [(AVPlayer *)player setRate:g_speedRate];
                NSLog(@"[XMSkipAd] XMIAdVideoPlayer 加速 %.0f", g_speedRate);
            }
        } @catch (NSException *e) {}
    }
}
%end

// Hook XMIAdNewVideoPlayer
%hook XMIAdNewVideoPlayer
- (void)play {
    %orig;
    if (g_speedUp) {
        @try {
            id player = [self valueForKey:@"player"];
            if (player && [player isKindOfClass:[AVPlayer class]]) {
                [(AVPlayer *)player setRate:g_speedRate];
            }
        } @catch (NSException *e) {}
    }
}
%end

// ============================================================
#pragma mark - 广告完成/验证 Hook（自动模式用）
// ============================================================

// Hook verifyRewardWithDurationTime 强制成功
%hook NSObject
- (void)verifyRewardWithDurationTime:(NSTimeInterval)duration 
                                type:(NSInteger)type 
                             success:(id)success 
                                fail:(id)fail {
    if (g_autoMode) {
        NSLog(@"[XMSkipAd] verifyReward 强制成功");
        if (success) {
            void (^block)(void) = success;
            dispatch_async(dispatch_get_main_queue(), ^{ block(); });
            return;  // 不调原方法
        }
    }
    %orig;
}
%end

// Hook XMVideoPlayletADAuthCore 直接领奖
%hook XMVideoPlayletADAuthCore
- (void)innerClaimRewardDurationWithAdMateriel:(id)materiel 
                                          trackId:(long long)trackId 
                                          albumId:(long long)albumId 
                                       completion:(id)completion {
    if (g_autoMode) {
        NSLog(@"[XMSkipAd] innerClaimReward 强制成功");
        if (completion) {
            void (^block)(BOOL, id) = completion;
            block(YES, @{@"balance": @"9999", @"success": @"1"});
        }
        // 同时调原方法尝试
    }
    %orig;
}
%end

// ============================================================
#pragma mark - XMRewardVideoViewController Hook
// ============================================================

%hook XMRewardVideoViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    NSLog(@"[XMSkipAd] XMRewardVideoViewController 已显示");
    
    if (g_autoMode) {
        // 自动模式：延迟执行
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self autoExecute];
        });
    }
}

%new
- (void)autoExecute {
    NSLog(@"[XMSkipAd] 自动模式执行");
    // 1. 强制跳过
    ForceSkipAd(self);
    // 2. 点击按钮
    if (g_autoClick) {
        FindAndClickButtons(self.view);
    }
    // 3. 延迟后尝试关闭
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       TryCloseAd(self);
                   });
}

%end

// ============================================================
#pragma mark - CSJ 穿山甲广告 Hook
// ============================================================

%hook CSJRewardedVideoAdViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    NSLog(@"[XMSkipAd] CSJ 广告 VC 已显示");
    if (g_autoMode) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           ForceSkipAd(self);
                           FindAndClickButtons(self.view);
                       });
    }
}
%end

// Hook CSJ 的播放器加速
%hook CSJNativeExpressRewardedVideoAdDisplayViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    if (g_autoMode) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           FindAndClickButtons(self.view);
                           ForceSkipAd(self);
                       });
    }
}
%end

// ============================================================
#pragma mark - GDT 腾讯广告 Hook
// ============================================================

%hook GDTRewardVideoAd
- (void)setDelegate:(id)delegate {
    NSLog(@"[XMSkipAd] GDT RewardVideoAd delegate 设置");
    %orig;
}
%end

// ============================================================
#pragma mark - 悬浮按钮 UI
// ============================================================

static void CreateFloatButton() {
    @try {
        // 获取主屏幕
        CGRect screenBounds = [UIScreen mainScreen].bounds;
        
        // 创建悬浮窗口（用 UIWindowScene 兼容 iOS 13+）
        if (@available(iOS 13.0, *)) {
            NSSet *scenes = [UIApplication sharedApplication].connectedScenes;
            for (UIWindowScene *scene in scenes) {
                if (scene.activationState == UISceneActivationStateForegroundActive) {
                    g_floatWindow = [[UIWindow alloc] initWithWindowScene:scene];
                    break;
                }
            }
        }
        if (!g_floatWindow) {
            g_floatWindow = [[UIWindow alloc] initWithFrame:CGRectMake(screenBounds.size.width - 60, 100, 50, 50)];
        }
        
        g_floatWindow.frame = CGRectMake(screenBounds.size.width - 60, 120, 50, 50);
        g_floatWindow.windowLevel = UIWindowLevelAlert + 100;
        g_floatWindow.backgroundColor = [UIColor clearColor];
        g_floatWindow.hidden = NO;
        g_floatWindow.rootViewController = [UIViewController new];
        g_floatWindow.userInteractionEnabled = YES;
        
        // 悬浮按钮
        g_floatBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        g_floatBtn.frame = CGRectMake(0, 0, 50, 50);
        g_floatBtn.layer.cornerRadius = 25;
        g_floatBtn.layer.masksToBounds = YES;
        g_floatBtn.backgroundColor = [UIColor colorWithRed:0.9 green:0.1 blue:0.2 alpha:0.85];
        [g_floatBtn setTitle:@"🎵" forState:UIControlStateNormal];
        g_floatBtn.titleLabel.font = [UIFont systemFontOfSize:22];
        [g_floatBtn addTarget:[NSNull null] action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
        
        // 拖拽手势
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:[NSNull null] action:@selector(dragFloatBtn:)];
        [g_floatBtn addGestureRecognizer:pan];
        
        [g_floatWindow addSubview:g_floatBtn];
        NSLog(@"[XMSkipAd] 悬浮按钮创建成功");
        
    } @catch (NSException *e) {
        NSLog(@"[XMSkipAd] 创建悬浮按钮失败: %@", e);
    }
}

// 按钮动作实现（用 C 函数，避免 ARC 问题）
static void toggleMenuAction() {
    g_menuVisible = !g_menuVisible;
    if (g_menuVisible) {
        ShowMenu();
    } else {
        HideMenu();
    }
}

static void ShowMenu() {
    if (!g_floatWindow) return;
    
    [g_menuView removeFromSuperview];
    g_menuView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 160, 280)];
    g_menuView.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.95];
    g_menuView.layer.cornerRadius = 12;
    g_menuView.layer.masksToBounds = YES;
    
    NSArray *items = @[
        @{@"title": @"🚀 自动模式", @"key": @"auto", @"on": @(g_autoMode)},
        @{@"title": @"⚡ 加速播放", @"key": @"speed", @"on": @(g_speedUp)},
        @{@"title": @"👆 自动点击", @"key": @"click", @"on": @(g_autoClick)},
        @{@"title": @"⏭ 强制跳过", @"key": @"skip", @"on": @(g_forceSkip)},
        @{@"title": @"🎁 一键领取", @"key": @"claim"},
        @{@"title": @"❌ 关闭菜单", @"key": @"close"},
    ];
    
    for (NSInteger i = 0; i < items.count; i++) {
        NSDictionary *item = items[i];
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.frame = CGRectMake(10, 10 + i * 38, 140, 34);
        btn.layer.cornerRadius = 6;
        btn.titleLabel.font = [UIFont boldSystemFontOfSize:13];
        
        NSString *title = item[@"title"];
        if ([item[@"on"] boolValue]) {
            btn.backgroundColor = [UIColor colorWithRed:0.2 green:0.6 blue:0.9 alpha:1.0];
            title = [title stringByAppendingString:@" ✅"];
        } else {
            btn.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1.0];
        }
        [btn setTitle:title forState:UIControlStateNormal];
        btn.tag = 1000 + i;
        [btn addTarget:[NSNull null] action:@selector(menuButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [g_menuView addSubview:btn];
    }
    
    // 放到悬浮按钮旁边
    CGRect btnFrame = g_floatBtn.frame;
    CGRect winFrame = g_floatWindow.frame;
    g_menuView.frame = CGRectMake(winFrame.origin.x - 165, winFrame.origin.y, 160, 280);
    [g_floatWindow addSubview:g_menuView];
}

static void HideMenu() {
    [UIView animateWithDuration:0.2 animations:^{
        g_menuView.alpha = 0;
    } completion:^(BOOL finished) {
        [g_menuView removeFromSuperview];
        g_menuView = nil;
    }];
}

// 菜单按钮点击处理
static void menuButtonTappedAction(UIButton *sender) {
    NSInteger idx = sender.tag - 1000;
    NSLog(@"[XMSkipAd] 菜单按钮 %ld 被点击", (long)idx);
    
    switch (idx) {
        case 0: // 自动模式
            g_autoMode = !g_autoMode;
            g_speedUp = g_autoMode;
            g_autoClick = g_autoMode;
            g_forceSkip = g_autoMode;
            ShowMenu(); // 刷新
            if (g_autoMode) {
                StartAutoTimer();
                NSLog(@"[XMSkipAd] 自动模式 已开启");
            } else {
                StopAutoTimer();
                NSLog(@"[XMSkipAd] 自动模式 已关闭");
            }
            break;
        case 1: // 加速播放
            g_speedUp = !g_speedUp;
            ShowMenu();
            NSLog(@"[XMSkipAd] 加速播放: %@", g_speedUp ? @"开" : @"关");
            break;
        case 2: // 自动点击
            g_autoClick = !g_autoClick;
            ShowMenu();
            NSLog(@"[XMSkipAd] 自动点击: %@", g_autoClick ? @"开" : @"关");
            break;
        case 3: // 强制跳过
            g_forceSkip = !g_forceSkip;
            ShowMenu();
            ForceSkipEverywhere();
            NSLog(@"[XMSkipAd] 强制跳过: %@", g_forceSkip ? @"开" : @"关");
            break;
        case 4: // 一键领取
            NSLog(@"[XMSkipAd] 一键领取 触发");
            TriggerClaimReward();
            break;
        case 5: // 关闭菜单
            g_menuVisible = NO;
            HideMenu();
            break;
    }
}

// 启动自动定时器
static void StartAutoTimer() {
    StopAutoTimer();
    g_autoTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        AutoTimerTick();
    }];
    NSLog(@"[XMSkipAd] 自动定时器已启动");
}

static void StopAutoTimer() {
    if (g_autoTimer) {
        [g_autoTimer invalidate];
        g_autoTimer = nil;
    }
}

static void AutoTimerTick() {
    // 每秒自动点击当前屏幕上的按钮
    UIWindow *keyWindow = nil;
    if (@available(iOS 13.0, *)) {
        for (UIWindowScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                    if (w.isKeyWindow) { keyWindow = w; break; }
                }
            }
            if (keyWindow) break;
        }
    }
    if (!keyWindow) keyWindow = [UIApplication sharedApplication].keyWindow;
    if (keyWindow) {
        FindAndClickButtons(keyWindow);
    }
    // 强制跳过
    if (g_forceSkip) {
        ForceSkipEverywhere();
    }
}

// 到处强制跳过
static void ForceSkipEverywhere() {
    UIWindow *keyWindow = [UIApplication sharedApplication].keyWindow;
    if (keyWindow) {
        ForceSkipInView(keyWindow);
    }
}

static void ForceSkipInView(UIView *view) {
    if (!view) return;
    // 尝试找广告 VC 并强制跳过
    for (UIView *subview in view.subviews) {
        // 给所有按钮发点击事件（模拟落地页点击）
        if ([subview isKindOfClass:[UIButton class]]) {
            UIButton *btn = (UIButton *)subview;
            [btn sendActionsForControlEvents:UIControlEventTouchUpInside];
        }
        ForceSkipInView(subview);
    }
}

// 一键领取奖励
static void TriggerClaimReward() {
    NSLog(@"[XMSkipAd] 尝试一键领取奖励...");
    // 找当前顶层 VC
    UIViewController *topVC = TopViewController();
    if (topVC) {
        NSLog(@"[XMSkipAd] 顶层 VC: %@", NSStringFromClass([topVC class]));
        // 强制关广告
        TryCloseAd(topVC);
        // 点击
        FindAndClickButtons(topVC.view);
    }
    // 强制验证成功
    g_autoMode = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       g_autoMode = g_autoMode;
                   });
}

static UIViewController *TopViewController() {
    UIWindow *window = [UIApplication sharedApplication].keyWindow;
    if (!window) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if (w.isKeyWindow) { window = w; break; }
        }
    }
    if (!window) return nil;
    return TopVCFromVC(window.rootViewController);
}

static UIViewController *TopVCFromVC(UIViewController *vc) {
    if ([vc isKindOfClass:[UITabBarController class]]) {
        return TopVCFromVC(((UITabBarController *)vc).selectedViewController);
    } else if ([vc isKindOfClass:[UINavigationController class]]) {
        return TopVCFromVC(((UINavigationController *)vc).visibleViewController);
    } else if (vc.presentedViewController) {
        return TopVCFromVC(vc.presentedViewController);
    }
    return vc;
}

// 拖拽悬浮按钮
static void DragFloatBtn(UIPanGestureRecognizer *gesture) {
    if (!g_floatWindow) return;
    CGPoint translation = [gesture translationInView:g_floatWindow];
    CGRect frame = g_floatWindow.frame;
    frame.origin.x += translation.x;
    frame.origin.y += translation.y;
    // 限制在屏幕内
    CGRect screen = [UIScreen mainScreen].bounds;
    frame.origin.x = MAX(0, MIN(screen.size.width - frame.size.width, frame.origin.x));
    frame.origin.y = MAX(0, MIN(screen.size.height - frame.size.height, frame.origin.y));
    g_floatWindow.frame = frame;
    [gesture setTranslation:CGPointZero inView:g_floatWindow];
}

// ============================================================
#pragma mark - Constructor - Tweak 加载
// ============================================================

// 给 NSNull 添加方法（用于按钮回调）
@interface NSNull (XMSkipAd)
- (void)toggleMenu;
- (void)dragFloatBtn:(UIPanGestureRecognizer *)gesture;
- (void)menuButtonTapped:(UIButton *)sender;
@end

@implementation NSNull (XMSkipAd)
- (void)toggleMenu { toggleMenuAction(); }
- (void)dragFloatBtn:(UIPanGestureRecognizer *)gesture { DragFloatBtn(gesture); }
- (void)menuButtonTapped:(UIButton *)sender { menuButtonTappedAction(sender); }
@end

__attribute__((constructor))
static void TweakConstructor() {
    NSLog(@"✅ [XMSkipAd] Tweak 已加载！v1.0");
    NSLog(@"✅ [XMSkipAd] 喜马拉雅广告助手 - 悬浮按钮即将显示");
    
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       CreateFloatButton();
                       NSLog(@"✅ [XMSkipAd] 悬浮按钮已创建");
                   });
}
