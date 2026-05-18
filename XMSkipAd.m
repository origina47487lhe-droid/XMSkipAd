/*
 * XMSkipAd.m
 * 喜马拉雅广告加速 + 自动点击 + 悬浮按钮（纯 Obj-C，无 Logos 依赖）
 * 编译：clang -dynamiclib -arch arm64 XMSkipAd.m -o XMSkipAd.dylib -isysroot ...
 * GitHub Actions 自动编译版本
 */

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

// ============================================================
#pragma mark - 全局状态
// ============================================================
static BOOL g_autoMode = NO;
static BOOL g_speedUp = NO;
static BOOL g_autoClick = NO;
static BOOL g_forceSkip = NO;
static float g_speedRate = 16.0f;
static NSTimer *g_autoTimer = nil;
static UIView *g_floatButton = nil;
static UIView *g_menuView = nil;
static BOOL g_menuVisible = NO;
static UIWindow *g_floatWindow = nil;

// ============================================================
#pragma mark - 工具函数声明
// ============================================================
static void FindAndClickButtons(UIView *view);
static void ForceSkipAd(id controller);
static void TryCloseAd(id controller);
static void CreateFloatButton(void);
static void ShowMenu(void);
static void HideMenu(void);
static void toggleMenuHandler(void);
static void menuButtonTappedHandler(UIButton *sender);
static void DragFloatBtnHandler(UIPanGestureRecognizer *gesture);
static UIViewController *TopViewController(void);
static UIViewController *TopVCFromVC(UIViewController *vc);

// ============================================================
#pragma mark - Method Swizzle 辅助宏
// ============================================================
#define SWIZZLE_CLASS(clazz, originalSelector, swizzledSelector, newImpBlock) \
    do { \
        Class swizzClass = NSClassFromString(clazz); \
        if (swizzClass) { \
            SEL origSel = NSSelectorFromString(originalSelector); \
            SEL swizzSel = NSSelectorFromString(swizzledSelector); \
            IMP newImp = imp_implementationWithBlock(newImpBlock); \
            Method origMethod = class_getInstanceMethod(swizzClass, origSel); \
            if (origMethod) { \
                method_setImplementation(origMethod, newImp); \
            } else { \
                class_addMethod(swizzClass, origSel, newImp, "v@:"); \
            } \
        } \
    } while(0)

// ============================================================
#pragma mark - AVPlayer Hook
// ============================================================
__attribute__((constructor))
static void HookAVPlayer() {
    Class cls = NSClassFromString(@"AVPlayer");
    if (!cls) return;
    
    // Hook setRate:
    Method m = class_getInstanceMethod(cls, NSSelectorFromString(@"setRate:"));
    if (m) {
        IMP origImp = method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self, float rate) {
            if (g_speedUp) {
                NSLog(@"[XMSkipAd] AVPlayer.setRate 强制 %.0f", g_speedRate);
                ((void (*)(id, SEL, float))origImp)(self, @selector(setRate:), g_speedRate);
            } else {
                ((void (*)(id, SEL, float))origImp)(self, @selector(setRate:), rate);
            }
        }));
    }
    
    // Hook rate getter
    m = class_getInstanceMethod(cls, NSSelectorFromString(@"rate"));
    if (m) {
        IMP origImp = method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^float(id self) {
            if (g_speedUp) return g_speedRate;
            return ((float (*)(id, SEL))origImp)(self, @selector(rate));
        }));
    }
    
    NSLog(@"[XMSkipAd] AVPlayer Hooked");
}

// ============================================================
#pragma mark - XMRewardVideoViewController Hook
// ============================================================
__attribute__((constructor))
static void HookXMRewardVideoViewController() {
    Class cls = NSClassFromString(@"XMRewardVideoViewController");
    if (!cls) {
        NSLog(@"[XMSkipAd] XMRewardVideoViewController not found");
        return;
    }
    
    // Hook viewDidAppear:
    Method m = class_getInstanceMethod(cls, NSSelectorFromString(@"viewDidAppear:"));
    if (m) {
        IMP origImp = method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self, BOOL animated) {
            NSLog(@"[XMSkipAd] XMRewardVideoViewController viewDidAppear");
            ((void (*)(id, SEL, BOOL))origImp)(self, @selector(viewDidAppear:), animated);
            
            if (g_autoMode) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    ForceSkipAd(self);
                    if (g_autoClick) {
                        FindAndClickButtons([self valueForKey:@"view"] ?: [self view]);
                    }
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        TryCloseAd(self);
                    });
                });
            }
        }));
    }
    
    // 添加辅助方法（用关联对象）
    SEL clickSel = NSSelectorFromString(@"xmskip_clickAllButtons:");
    Method clickMethod = class_getInstanceMethod(cls, clickSel);
    if (!clickMethod) {
        class_addMethod(cls, clickSel, imp_implementationWithBlock(^(id self, UIView *view) {
            FindAndClickButtons(view);
        }), "v@:@");
    }
    
    NSLog(@"[XMSkipAd] XMRewardVideoViewController Hooked");
}

// ============================================================
#pragma mark - XMIAdVideoPlayer Hook
// ============================================================
__attribute__((constructor))
static void HookXMIAdVideoPlayer() {
    Class cls = NSClassFromString(@"XMIAdVideoPlayer");
    if (!cls) { NSLog(@"[XMSkipAd] XMIAdVideoPlayer not found"); return; }
    
    Method m = class_getInstanceMethod(cls, NSSelectorFromString(@"play"));
    if (m) {
        IMP origImp = method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self) {
            ((void (*)(id, SEL))origImp)(self, @selector(play));
            if (g_speedUp) {
                @try {
                    id player = [self valueForKey:@"player"];
                    if (player && [player isKindOfClass:NSClassFromString(@"AVPlayer")]) {
                        [(AVPlayer *)player setRate:g_speedRate];
                        NSLog(@"[XMSkipAd] XMIAdVideoPlayer 加速 %.0f", g_speedRate);
                    }
                } @catch (NSException *e) {}
            }
        }));
    }
    NSLog(@"[XMSkipAd] XMIAdVideoPlayer Hooked");
}

// ============================================================
#pragma mark - XMIAdNewVideoPlayer Hook
// ============================================================
__attribute__((constructor))
static void HookXMIAdNewVideoPlayer() {
    Class cls = NSClassFromString(@"XMIAdNewVideoPlayer");
    if (!cls) { NSLog(@"[XMSkipAd] XMIAdNewVideoPlayer not found"); return; }
    
    Method m = class_getInstanceMethod(cls, NSSelectorFromString(@"play"));
    if (m) {
        IMP origImp = method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(^(id self) {
            ((void (*)(id, SEL))origImp)(self, @selector(play));
            if (g_speedUp) {
                @try {
                    id player = [self valueForKey:@"player"];
                    if (player) [(AVPlayer *)player setRate:g_speedRate];
                } @catch (NSException *e) {}
            }
        }));
    }
    NSLog(@"[XMSkipAd] XMIAdNewVideoPlayer Hooked");
}

// ============================================================
#pragma mark - 自动点击 + 强制跳过 实现
// ============================================================
void FindAndClickButtons(UIView *view) {
    if (!view) return;
    NSArray *subviews = [view subviews];
    for (UIView *subview in subviews) {
        NSString *clsName = NSStringFromClass([subview class]);
        if ([clsName containsString:@"UIButton"] || [subview isKindOfClass:[UIButton class]]) {
            UIButton *btn = (UIButton *)subview;
            NSString *title = [btn titleForState:UIControlStateNormal];
            NSLog(@"[XMSkipAd] 点击按钮: %@", title ?: @"无标题");
            [btn sendActionsForControlEvents:UIControlEventTouchUpInside];
            [btn sendActionsForControlEvents:UIControlEventTouchDown];
        }
        FindAndClickButtons(subview);
    }
}

void ForceSkipAd(id controller) {
    @try { [controller setValue:@YES forKey:@"canSkip"]; NSLog(@"[XMSkipAd] canSkip=YES"); } @catch (NSException *e) {}
    @try { [controller setValue:@(0) forKey:@"rewardedSkipTime"]; } @catch (NSException *e) {}
    @try { [controller setValue:@YES forKey:@"skipTimeEnable"]; } @catch (NSException *e) {}
}

void TryCloseAd(id controller) {
    NSArray *sels = @[@"rewardVideoDidClose:withObject:",
                     @"adDidComplete:",
                     @"rewardVideoDidFinishPlaying:",
                     @"onAdClose", @"closeAd", @"skipAd"];
    for (NSString *selName in sels) {
        SEL sel = NSSelectorFromString(selName);
        if ([controller respondsToSelector:sel]) {
            NSLog(@"[XMSkipAd] 调用: %@", selName);
            @try { [controller performSelector:sel withObject:nil withObject:nil]; } @catch (NSException *e) {}
        }
    }
    if ([controller respondsToSelector:@selector(dismissViewControllerAnimated:completion:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [controller dismissViewControllerAnimated:YES completion:nil];
        });
    }
}

// ============================================================
#pragma mark - 悬浮按钮 UI
// ============================================================
void CreateFloatButton() {
    @try {
        UIWindow *win = nil;
        if (@available(iOS 13.0, *)) {
            NSSet *scenes = [[UIApplication sharedApplication] connectedScenes];
            for (id scene in [scenes allObjects]) {
                if ([scene isKindOfClass:NSClassFromString(@"UIWindowScene")]) {
                    win = [[UIWindow alloc] initWithWindowScene:scene];
                    break;
                }
            }
        }
        if (!win) {
            win = [[UIWindow alloc] initWithFrame:CGRectMake([UIScreen mainScreen].bounds.size.width - 60, 120, 50, 50)];
        }
        win.frame = CGRectMake([UIScreen mainScreen].bounds.size.width - 60, 120, 50, 50);
        win.windowLevel = UIWindowLevelAlert + 100;
        win.backgroundColor = [UIColor clearColor];
        win.hidden = NO;
        win.rootViewController = [UIViewController new];
        g_floatWindow = win;
        
        g_floatButton = [[UIButton alloc] initWithFrame:CGRectMake(0, 0, 50, 50)];
        UIButton *btn = (UIButton *)g_floatButton;
        btn.layer.cornerRadius = 25;
        btn.layer.masksToBounds = YES;
        btn.backgroundColor = [UIColor colorWithRed:0.9 green:0.1 blue:0.2 alpha:0.85];
        [btn setTitle:@"🎵" forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:22];
        [btn addTarget:[NSNull null] action:@selector(xmskip_toggleMenu) forControlEvents:UIControlEventTouchUpInside];
        
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:[NSNull null] action:@selector(xmskip_dragFloatBtn:)];
        [btn addGestureRecognizer:pan];
        
        [win addSubview:btn];
        NSLog(@"[XMSkipAd] ✅ 悬浮按钮已创建");
    } @catch (NSException *e) {
        NSLog(@"[XMSkipAd] 创建悬浮按钮失败: %@", e);
    }
}

void ShowMenu() {
    if (!g_floatWindow) return;
    [g_menuView removeFromSuperview];
    
    g_menuView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 160, 280)];
    g_menuView.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.95];
    g_menuView.layer.cornerRadius = 12;
    g_menuView.layer.masksToBounds = YES;
    
    NSArray *items = @[
        @{@"title": @"🚀 自动模式", @"on": @(g_autoMode)},
        @{@"title": @"⚡ 加速播放", @"on": @(g_speedUp)},
        @{@"title": @"👆 自动点击", @"on": @(g_autoClick)},
        @{@"title": @"⏭ 强制跳过", @"on": @(g_forceSkip)},
        @{@"title": @"🎁 一键领取", @"on": @(NO)},
        @{@"title": @"❌ 关闭菜单", @"on": @(NO)},
    ];
    
    for (NSInteger i = 0; i < items.count; i++) {
        NSDictionary *item = items[i];
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.frame = CGRectMake(10, 10 + i * 38, 140, 34);
        btn.layer.cornerRadius = 6;
        btn.titleLabel.font = [UIFont boldSystemFontOfSize:12];
        
        BOOL isOn = [item[@"on"] boolValue];
        NSString *title = item[@"title"];
        if (isOn) {
            btn.backgroundColor = [UIColor colorWithRed:0.2 green:0.6 blue:0.9 alpha:1.0];
            title = [title stringByAppendingString:@" ✅"];
        } else {
            btn.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1.0];
        }
        [btn setTitle:title forState:UIControlStateNormal];
        btn.tag = 1000 + i;
        [btn addTarget:[NSNull null] action:@selector(xmskip_menuButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [g_menuView addSubview:btn];
    }
    
    CGRect btnFrame = g_floatButton.frame;
    CGRect winFrame = g_floatWindow.frame;
    g_menuView.frame = CGRectMake(winFrame.origin.x - 165, winFrame.origin.y, 160, 280);
    [g_floatWindow addSubview:g_menuView];
}

void HideMenu() {
    [UIView animateWithDuration:0.2 animations:^{
        g_menuView.alpha = 0;
    } completion:^(BOOL finished) {
        [g_menuView removeFromSuperview];
        g_menuView = nil;
    }];
}

// NSNull 扩展（处理按钮事件）
@interface NSNull (XMSkipAd)
+ (void)load;
@end

@implementation NSNull (XMSkipAd)
+ (void)load {
    // 交换 +load 来注入我们的方法（实际上 NSNull 已经存在，不能这样）
    // 改用分类在运行时添加方法
}
@end

// 用 C 函数作为按钮回调（避免 ARC 问题）
void toggleMenuHandler() {
    g_menuVisible = !g_menuVisible;
    if (g_menuVisible) ShowMenu(); else HideMenu();
}

void menuButtonTappedHandler(UIButton *sender) {
    NSInteger idx = sender.tag - 1000;
    NSLog(@"[XMSkipAd] 菜单按钮 %ld", (long)idx);
    switch (idx) {
        case 0:
            g_autoMode = !g_autoMode;
            g_speedUp = g_autoMode;
            g_autoClick = g_autoMode;
            g_forceSkip = g_autoMode;
            if (g_autoMode) {
                if (!g_autoTimer) {
                    g_autoTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
                        UIWindow *kw = [[UIApplication sharedApplication] keyWindow];
                        if (kw) FindAndClickButtons(kw);
                        if (g_forceSkip) {
                            UIViewController *top = TopViewController();
                            if (top) ForceSkipAd(top);
                        }
                    }];
                }
                NSLog(@"[XMSkipAd] 自动模式 开启");
            } else {
                [g_autoTimer invalidate];
                g_autoTimer = nil;
                NSLog(@"[XMSkipAd] 自动模式 关闭");
            }
            ShowMenu();
            break;
        case 1:
            g_speedUp = !g_speedUp;
            ShowMenu();
            NSLog(@"[XMSkipAd] 加速播放: %@", g_speedUp ? @"开" : @"关");
            break;
        case 2:
            g_autoClick = !g_autoClick;
            ShowMenu();
            NSLog(@"[XMSkipAd] 自动点击: %@", g_autoClick ? @"开" : @"关");
            break;
        case 3:
            g_forceSkip = !g_forceSkip;
            ShowMenu();
            NSLog(@"[XMSkipAd] 强制跳过: %@", g_forceSkip ? @"开" : @"关");
            break;
        case 4:
            NSLog(@"[XMSkipAd] 一键领取");
            TryCloseAd(TopViewController());
            FindAndClickButtons([TopViewController() view]);
            break;
        case 5:
            g_menuVisible = NO;
            HideMenu();
            break;
    }
}

void DragFloatBtnHandler(UIPanGestureRecognizer *gesture) {
    if (!g_floatWindow) return;
    CGPoint translation = [gesture translationInView:g_floatWindow];
    CGRect frame = g_floatWindow.frame;
    frame.origin.x += translation.x;
    frame.origin.y += translation.y;
    CGRect screen = [[UIScreen mainScreen] bounds];
    frame.origin.x = MAX(0, MIN(screen.size.width - frame.size.width, frame.origin.x));
    frame.origin.y = MAX(0, MIN(screen.size.height - frame.size.height, frame.origin.y));
    g_floatWindow.frame = frame;
    [gesture setTranslation:CGPointZero inView:g_floatWindow];
}

UIViewController *TopViewController() {
    UIWindow *window = [[UIApplication sharedApplication] keyWindow];
    if (!window) {
        if (@available(iOS 13.0, *)) {
            for (id scene in [[UIApplication sharedApplication] connectedScenes]) {
                if ([scene isKindOfClass:NSClassFromString(@"UIWindowScene")]) {
                    NSArray *windows = [scene valueForKey:@"windows"];
                    for (UIWindow *w in windows) {
                        if (w.isKeyWindow) { window = w; break; }
                    }
                }
                if (window) break;
            }
        }
    }
    if (!window) return nil;
    return TopVCFromVC(window.rootViewController);
}

UIViewController *TopVCFromVC(UIViewController *vc) {
    if ([vc isKindOfClass:[UITabBarController class]]) {
        return TopVCFromVC([(UITabBarController *)vc selectedViewController]);
    } else if ([vc isKindOfClass:[UINavigationController class]]) {
        return TopVCFromVC([(UINavigationController *)vc visibleViewController]);
    } else if (vc.presentedViewController) {
        return TopVCFromVC(vc.presentedViewController);
    }
    return vc;
}

// ============================================================
#pragma mark - Constructor（Tweak 入口）
// ============================================================
__attribute__((constructor))
static void TweakConstructor() {
    NSLog(@"✅ [XMSkipAd] dylib 已加载！v2.0");
    NSLog(@"✅ [XMSkipAd] 适用：喜马拉雅 iOS 9.4.51 + iOS 16.3 + TrollStore");
    
    // 延迟创建悬浮按钮
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       CreateFloatButton();
                       NSLog(@"✅ [XMSkipAd] 悬浮按钮已创建，请查看屏幕");
                   });
    
    NSLog(@"✅ [XMSkipAd] 所有 Hooks 已注册");
}
