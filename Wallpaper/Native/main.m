#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <WebKit/WebKit.h>

// The system desktop remains untouched. Only the settings window accepts input.
@interface RAYNDesktopWindow : NSWindow
@end

@implementation RAYNDesktopWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

// One page per active display. The primary page alone requests live data.
@interface RAYNPage : NSObject
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) WKWebView *web;
@property(nonatomic, copy) NSNumber *screenID;
@property(nonatomic) BOOL primary;
@property(nonatomic) BOOL settings;
@property(nonatomic) BOOL ready;
@property(nonatomic) BOOL failed;
@property(nonatomic) BOOL retried;
@end

@implementation RAYNPage
@end

static NSString *const RAYNSettings = @"wallpaperPreferences";
static NSString *const RAYNBridge = @"rayn";
static NSString *const RAYNCredit = @"raynCredit";
static const NSUInteger RAYNMessageLimit = 40 * 1024;

static NSWindowLevel RAYNDesktopLevel(void) {
    // The system background and Finder's icons occupy separate window levels.
    return CGWindowLevelForKey(kCGDesktopWindowLevelKey) + 1;
}

static BOOL RAYNIsLocalIndex(NSURL *url, NSURL *entry) {
    return entry.isFileURL && url.isFileURL &&
        (!url.host.length || [url.host isEqualToString:@"localhost"]) &&
        !url.query && !url.fragment &&
        [url.URLByResolvingSymlinksInPath.path isEqualToString:entry.URLByResolvingSymlinksInPath.path];
}

static BOOL RAYNAllowsMessage(RAYNPage *page, id type) {
    if (!page || page.failed || ![type isKindOfClass:[NSString class]]) return NO;
    if (!page.ready) return [type isEqualToString:@"ready"];
    if (page.settings) {
        return [type isEqualToString:@"save"] || [type isEqualToString:@"close"] ||
            [type isEqualToString:@"refresh"];
    }
    return page.primary && [type isEqualToString:@"weather"];
}

static BOOL RAYNAllowsCredit(id url) {
    return [url isKindOfClass:[NSString class]] &&
        ([url isEqualToString:@"https://open-meteo.com/"] ||
         [url isEqualToString:@"https://creativecommons.org/licenses/by/4.0/"]);
}

static NSData *RAYNEncode(id object) {
    if (![object isKindOfClass:[NSDictionary class]] ||
        ![NSJSONSerialization isValidJSONObject:object]) return nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    return data.length <= RAYNMessageLimit ? data : nil;
}

static NSDictionary *RAYNDecode(NSData *data) {
    if (!data.length || data.length > RAYNMessageLimit) return nil;
    id value = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

// Serialize twice so nested keys are parsed as data, never object-literal code.
static NSString *RAYNInitialScript(NSDictionary *host) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:host options:0 error:NULL];
    if (!json) return nil;
    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    NSData *quoted = [NSJSONSerialization dataWithJSONObject:@[text] options:0 error:NULL];
    NSString *array = [[NSString alloc] initWithData:quoted encoding:NSUTF8StringEncoding];
    return [NSString stringWithFormat:@"window.raynHost = JSON.parse(%@[0]);", array];
}

// The page cannot call this handler itself. Only a trusted click in the
// settings window is forwarded from WebKit's isolated client world.
static NSString *const RAYNLinkScript =
    @"window.addEventListener('click', event => {"
      "const link = event.target.closest?.('a[href]');"
      "if (!link) return;"
      "event.preventDefault();"
      "if (event.isTrusted && !link.hasAttribute('download'))"
        "window.webkit.messageHandlers.raynCredit.postMessage(link.href);"
    "}, true);";

@interface RAYNApp : NSObject <NSApplicationDelegate, NSWindowDelegate,
                              WKNavigationDelegate, WKScriptMessageHandler>
@end

@implementation RAYNApp {
    NSURL *_entry;
    NSStatusItem *_item;
    NSMenuItem *_toggle;
    NSArray<RAYNPage *> *_desktops;
    RAYNPage *_panel;
    NSDictionary *_preferences;
    NSDictionary *_weather;
    BOOL _paused;
    BOOL _asleep;
    BOOL _displaysAsleep;
    BOOL _locked;
    BOOL _inactiveSession;
    BOOL _exiting;
    BOOL _refreshPending;
}

- (NSArray<RAYNPage *> *)pages {
    return _panel ? [_desktops arrayByAddingObject:_panel] : _desktops;
}

- (RAYNPage *)pageForWeb:(WKWebView *)web {
    if (!web) return nil;
    for (RAYNPage *page in [self pages]) if (page.web == web) return page;
    return nil;
}

- (NSDictionary *)hostFor:(RAYNPage *)page {
    return @{
        @"mode": page.settings ? @"settings" : @"desktop",
        @"primary": @(page.primary),
        @"paused": @(_paused),
        @"sleeping": @(_asleep || _displaysAsleep || _locked || _inactiveSession),
        @"lowPower": @([[NSProcessInfo processInfo] isLowPowerModeEnabled]),
        @"reduceMotion": @([NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion),
        @"preferences": _preferences
    };
}

- (void)send:(NSDictionary *)message to:(RAYNPage *)page {
    if (!page.ready || !RAYNIsLocalIndex(page.web.URL, _entry)) return;
    [page.web callAsyncJavaScript:@"window.raynReceive(message);"
                       arguments:@{@"message": message}
                         inFrame:nil
                  inContentWorld:[WKContentWorld pageWorld]
               completionHandler:nil];
}

- (void)sendHost:(RAYNPage *)page {
    [self send:@{@"type": @"host", @"host": [self hostFor:page]} to:page];
}

- (void)publishHost {
    for (RAYNPage *page in [self pages]) [self sendHost:page];
}

- (void)reload:(RAYNPage *)page {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkReady:) object:page];
    page.ready = NO;
    page.failed = NO;
    WKUserContentController *content = page.web.configuration.userContentController;
    [content removeAllUserScripts];
    NSString *source = RAYNInitialScript([self hostFor:page]);
    if (!source) return;
    [content addUserScript:[[WKUserScript alloc] initWithSource:source
                                                 injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                              forMainFrameOnly:YES]];
    if (page.settings) {
        [content addUserScript:[[WKUserScript alloc] initWithSource:RAYNLinkScript
                                                     injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                  forMainFrameOnly:YES
                                                    inContentWorld:[WKContentWorld defaultClientWorld]]];
    }
    [page.web loadFileURL:_entry allowingReadAccessToURL:_entry.URLByDeletingLastPathComponent];
}

- (void)attach:(RAYNPage *)page {
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];
    config.preferences.javaScriptCanOpenWindowsAutomatically = NO;
    [config.userContentController addScriptMessageHandler:self name:RAYNBridge];
    if (page.settings) {
        [config.userContentController addScriptMessageHandler:self
            contentWorld:[WKContentWorld defaultClientWorld] name:RAYNCredit];
    }
    NSWindow *window = page.window;
    window.releasedWhenClosed = NO;
    window.restorable = NO;
    window.backgroundColor = [NSColor colorWithSRGBRed:0.08 green:0.13 blue:0.21 alpha:1];
    WKWebView *web = [[WKWebView alloc] initWithFrame:window.contentView.bounds configuration:config];
    web.navigationDelegate = self;
    web.underPageBackgroundColor = window.backgroundColor;
    web.allowsBackForwardNavigationGestures = NO;
    window.contentView = web;
    page.web = web;
    [self reload:page];
}

- (void)detach:(RAYNPage *)page {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkReady:) object:page];
    page.ready = NO;
    page.web.navigationDelegate = nil;
    [page.web.configuration.userContentController removeScriptMessageHandlerForName:RAYNBridge];
    if (page.settings) {
        [page.web.configuration.userContentController removeScriptMessageHandlerForName:RAYNCredit
            contentWorld:[WKContentWorld defaultClientWorld]];
    }
    [page.web stopLoading];
    page.window.delegate = nil;
    [page.window orderOut:nil];
}

- (void)updateDisplays {
    if (_exiting) return;
    NSArray<NSScreen *> *screens = [NSScreen screens];
    NSMutableArray<RAYNPage *> *next = [NSMutableArray array];
    NSMutableArray<RAYNPage *> *added = [NSMutableArray array];
    for (NSScreen *screen in screens) {
        NSNumber *display = screen.deviceDescription[@"NSScreenNumber"];
        RAYNPage *page = nil;
        for (RAYNPage *previous in _desktops) {
            if ([previous.screenID isEqual:display]) {
                page = previous;
                break;
            }
        }
        if (!page) {
            page = [RAYNPage new];
            page.screenID = display;
            NSWindow *window = [[RAYNDesktopWindow alloc] initWithContentRect:screen.frame
                styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
            window.level = RAYNDesktopLevel();
            window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle;
            window.animationBehavior = NSWindowAnimationBehaviorNone;
            window.ignoresMouseEvents = YES;
            window.excludedFromWindowsMenu = YES;
            window.canHide = NO;
            window.hidesOnDeactivate = NO;
            window.hasShadow = NO;
            window.opaque = YES;
            page.window = window;
            [added addObject:page];
        }
        page.primary = next.count == 0;
        [page.window setFrame:screen.frame display:YES];
        [next addObject:page];
    }
    for (RAYNPage *old in _desktops) {
        if (![next containsObject:old]) {
            [self detach:old];
            [old.window close];
        }
    }
    _desktops = [next copy];
    for (RAYNPage *page in added) [self attach:page];
    [self publishHost];
}

- (void)showSettings:(id)sender {
    if (_exiting) return;
    if (!_panel) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 660, 590)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:NO];
        window.title = @"RAYN 天气壁纸";
        window.contentMinSize = NSMakeSize(500, 480);
        window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace;
        window.delegate = self;
        [window center];
        _panel = [RAYNPage new];
        _panel.settings = YES;
        _panel.window = window;
        [self attach:_panel];
    } else if (_panel.failed) {
        _panel.retried = NO;
        [self reload:_panel];
    }
    if (_panel.window.isMiniaturized) [_panel.window deminiaturize:nil];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
    [_panel.window makeKeyAndOrderFront:nil];
}

- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object == _panel.window) {
        [self detach:_panel];
        _panel = nil;
    }
}

- (void)refresh:(id)sender {
    _refreshPending = YES;
    for (RAYNPage *page in [self pages]) {
        if (page.failed) {
            page.retried = NO;
            [self reload:page];
        } else if (page.primary && page.ready) {
            [self send:@{@"type": @"refresh"} to:page];
            _refreshPending = NO;
        }
    }
}

- (void)pause:(id)sender {
    _paused = !_paused;
    _toggle.title = _paused ? @"继续播放" : @"暂停动态效果";
    [self publishHost];
}

- (void)quit:(id)sender {
    [[NSApplication sharedApplication] terminate:nil];
}

- (void)installKeyEquivalents {
    // A menu-bar app has no storyboard to provide standard editing commands.
    // Route these to the current responder without reading the clipboard.
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];
    NSMenu *app = [[NSMenu alloc] initWithTitle:@"RAYN"];
    [bar addItemWithTitle:@"RAYN" action:NULL keyEquivalent:@""].submenu = app;
    [app addItemWithTitle:@"壁纸设置…" action:@selector(showSettings:) keyEquivalent:@","].target = self;
    [app addItemWithTitle:@"关闭窗口" action:@selector(performClose:) keyEquivalent:@"w"];
    [app addItemWithTitle:@"退出 RAYN" action:@selector(quit:) keyEquivalent:@"q"].target = self;
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"编辑"];
    [bar addItemWithTitle:@"编辑" action:NULL keyEquivalent:@""].submenu = edit;
    [edit addItemWithTitle:@"剪切" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"拷贝" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"粘贴" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"全选" action:@selector(selectAll:) keyEquivalent:@"a"];
    [NSApplication sharedApplication].mainMenu = bar;
}

- (void)installMenu {
    [self installKeyEquivalents];
    _item = [[NSStatusBar systemStatusBar] statusItemWithLength:NSSquareStatusItemLength];
    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"cloud.sun" accessibilityDescription:@"RAYN 天气壁纸"];
    if (symbol) {
        symbol.template = YES;
        _item.button.image = symbol;
    } else {
        _item.button.title = @"云";
    }
    _item.button.toolTip = @"RAYN 天气壁纸";
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"RAYN"];
    [menu addItemWithTitle:@"壁纸设置…" action:@selector(showSettings:) keyEquivalent:@","].target = self;
    _toggle = [menu addItemWithTitle:@"暂停动态效果" action:@selector(pause:) keyEquivalent:@""];
    _toggle.target = self;
    [menu addItemWithTitle:@"立即刷新" action:@selector(refresh:) keyEquivalent:@"r"].target = self;
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItemWithTitle:@"退出 RAYN" action:@selector(quit:) keyEquivalent:@"q"].target = self;
    _item.menu = menu;
}

#pragma mark - Local page boundary

- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    RAYNPage *page = [self pageForWeb:web];
    NSURL *target = action.request.URL;
    if (page && !page.ready && action.targetFrame.isMainFrame && !action.shouldPerformDownload &&
        RAYNIsLocalIndex(target, _entry)) {
        decide(WKNavigationActionPolicyAllow);
        return;
    }
    decide(WKNavigationActionPolicyCancel);
}

- (void)userContentController:(WKUserContentController *)controller
      didReceiveScriptMessage:(WKScriptMessage *)message {
    RAYNPage *page = [self pageForWeb:message.webView];
    if (_exiting || !page || page.failed ||
        !message.frameInfo.isMainFrame || !RAYNIsLocalIndex(message.webView.URL, _entry) ||
        !RAYNIsLocalIndex(message.frameInfo.request.URL, _entry)) return;

    if ([message.name isEqualToString:RAYNCredit]) {
        if (!page.settings || !page.ready || message.world != [WKContentWorld defaultClientWorld] ||
            !RAYNAllowsCredit(message.body)) return;
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:message.body]
            configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
        return;
    }
    if (![message.name isEqualToString:RAYNBridge] || message.world != [WKContentWorld pageWorld] ||
        ![message.body isKindOfClass:[NSDictionary class]]) return;

    NSDictionary *body = message.body;
    NSString *type = body[@"type"];
    if (!RAYNAllowsMessage(page, type)) return;
    if ([type isEqualToString:@"ready"]) {
        page.ready = YES;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkReady:) object:page];
        [self sendHost:page];
        if (_weather && !page.primary) {
            [self send:@{@"type": @"weather", @"weather": _weather} to:page];
        }
        if (!page.settings) {
            [page.window orderBack:nil];
            BOOL allReady = YES;
            for (RAYNPage *other in _desktops) if (!other.ready) allReady = NO;
            if (allReady) _item.button.toolTip = @"RAYN 天气壁纸";
        }
        if (page.primary && _refreshPending) [self refresh:nil];
        return;
    }
    if ([type isEqualToString:@"save"]) {
        NSData *data = RAYNEncode(body[@"preferences"]);
        NSDictionary *updated = RAYNDecode(data);
        if (!updated) return;
        if (![_preferences[@"place"] isEqual:updated[@"place"]] ||
            ![_preferences[@"mode"] isEqual:updated[@"mode"]]) _weather = nil;
        _preferences = updated;
        [[NSUserDefaults standardUserDefaults] setObject:data forKey:RAYNSettings];
        [self publishHost];
    } else if ([type isEqualToString:@"close"]) {
        [page.window close];
    } else if ([type isEqualToString:@"refresh"]) {
        [self refresh:nil];
    } else if ([type isEqualToString:@"weather"]) {
        NSDictionary *updated = RAYNDecode(RAYNEncode(body[@"weather"]));
        if (!updated) return;
        _weather = updated;
        for (RAYNPage *other in [self pages]) {
            if (other != page) [self send:@{@"type": @"weather", @"weather": _weather} to:other];
        }
    }
}

// A failed page must not cover the real desktop. Keep the menu available
// even if WebKit cannot start so the user can retry or quit.
- (void)fail:(RAYNPage *)page {
    if (!page || page.failed || _exiting) return;
    page.ready = NO;
    page.failed = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkReady:) object:page];
    if (page.settings) {
        [page.window close];
        NSAlert *error = [NSAlert new];
        error.messageText = @"无法打开壁纸设置";
        error.informativeText = @"请重新打开设置。若问题仍然存在，请检查应用是否完整。";
        [error runModal];
    } else {
        [page.window orderOut:nil];
        _item.button.toolTip = @"壁纸暂时不可用，点「立即刷新」重试";
    }
}

- (void)checkReady:(RAYNPage *)page {
    if (!page.ready && [self pageForWeb:page.web] == page) [self fail:page];
}

- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    RAYNPage *page = [self pageForWeb:web];
    if (page && !page.ready) {
        [self performSelector:@selector(checkReady:) withObject:page afterDelay:15];
    }
}

- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)navigation
      withError:(NSError *)error {
    if (error.code != NSURLErrorCancelled) [self fail:[self pageForWeb:web]];
}

- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation
      withError:(NSError *)error {
    if (error.code != NSURLErrorCancelled) [self fail:[self pageForWeb:web]];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web {
    RAYNPage *page = [self pageForWeb:web];
    if (!page || _exiting) return;
    if (!page.settings) [page.window orderOut:nil];
    if (page.retried) {
        [self fail:page];
        return;
    }
    page.retried = YES;
    [self reload:page];
}

#pragma mark - App lifecycle

- (void)stateChanged:(NSNotification *)note {
    NSString *name = note.name;
    if ([name isEqualToString:NSWorkspaceWillSleepNotification]) _asleep = YES;
    if ([name isEqualToString:NSWorkspaceDidWakeNotification]) _asleep = NO;
    if ([name isEqualToString:NSWorkspaceScreensDidSleepNotification]) _displaysAsleep = YES;
    if ([name isEqualToString:NSWorkspaceScreensDidWakeNotification]) _displaysAsleep = NO;
    if ([name isEqualToString:NSWorkspaceSessionDidResignActiveNotification]) _inactiveSession = YES;
    if ([name isEqualToString:NSWorkspaceSessionDidBecomeActiveNotification]) _inactiveSession = NO;
    if ([name isEqualToString:@"com.apple.screenIsLocked"]) _locked = YES;
    if ([name isEqualToString:@"com.apple.screenIsUnlocked"]) _locked = NO;
    [self publishHost];
}

- (void)observeSystem {
    NSNotificationCenter *workspace = [NSWorkspace sharedWorkspace].notificationCenter;
    for (NSString *name in @[NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification,
        NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification,
        NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification,
        NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification]) {
        [workspace addObserver:self selector:@selector(stateChanged:) name:name object:nil];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(stateChanged:)
        name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    // Locking the active session need not put the computer or display to sleep.
    for (NSString *name in @[@"com.apple.screenIsLocked", @"com.apple.screenIsUnlocked"]) {
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(stateChanged:)
            name:name object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    }
}

- (void)applicationDidChangeScreenParameters:(NSNotification *)note {
    if (!_entry || _exiting) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateDisplays) object:nil];
    [self performSelector:@selector(updateDisplays) withObject:nil afterDelay:0.25];
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _entry = [[NSBundle mainBundle] URLForResource:@"index" withExtension:@"html" subdirectory:@"Wallpaper"];
    if (!_entry) {
        NSAlert *error = [NSAlert new];
        error.messageText = @"未找到壁纸资源";
        error.informativeText = @"请重新解压完整的 RAYN 天气壁纸应用。";
        [error runModal];
        [self quit:nil];
        return;
    }
    _desktops = [NSArray array];
    NSData *stored = [[NSUserDefaults standardUserDefaults] dataForKey:RAYNSettings];
    _preferences = RAYNDecode(stored) ?: [NSDictionary dictionary];
    [self installMenu];
    [self observeSystem];
    [self updateDisplays];
    if (!_preferences.count) [self showSettings:nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    if (_entry) [self showSettings:nil];
    return NO;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    return NO;
}

- (void)applicationWillTerminate:(NSNotification *)note {
    _exiting = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    for (RAYNPage *page in [self pages]) [self detach:page];
    if (_item) [[NSStatusBar systemStatusBar] removeStatusItem:_item];
}

@end

int main(void) {
    @autoreleasepool {
        NSApplication *application = [NSApplication sharedApplication];
        [application setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) RAYNApp *delegate = [RAYNApp new];
        application.delegate = delegate;
        [application run];
    }
    return 0;
}
