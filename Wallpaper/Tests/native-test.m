// Compile the actual host against Apple's SDK without starting NSApplication,
// WebKit, a desktop window, a network request, or a preferences store.
#import <JavaScriptCore/JavaScriptCore.h>
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include <stdio.h>
#define main RAYNApplicationEntry
#import "../Native/main.m"
#undef main

static int checked;
static int failed;

static void verify(BOOL condition, const char *check) {
    checked++;
    if (!condition) {
        failed++;
        fprintf(stderr, "FAIL %s\n", check);
    }
}

static void testPayloads(void) {
    NSDictionary *prefs = @{
        @"name": @"引号 \"'、反斜线 \\ 和换行\n天气\u2028\u2029☁️",
        @"place": [NSNull null], @"landscape": @YES, @"motion": @0.25,
        @"demo": @"']);window.injected=true;//",
        @"__proto__": @{@"unexpected": @YES}
    };
    verify([RAYNDecode(RAYNEncode(prefs)) isEqual:prefs], "JSON round trip");
    verify(!RAYNEncode(@[@"x"]), "reject top-level array");
    verify(!RAYNEncode(@{@"x": [NSData data]}), "reject non-JSON fields");
    verify(!RAYNDecode([@"{" dataUsingEncoding:NSUTF8StringEncoding]), "reject corrupt data");
    verify(!RAYNDecode([@"[]" dataUsingEncoding:NSUTF8StringEncoding]), "reject non-object JSON");
    verify(!RAYNDecode(nil), "empty settings");

    NSUInteger overhead = RAYNEncode(@{@"x": @""}).length;
    NSString *edge = [@"" stringByPaddingToLength:RAYNMessageLimit - overhead
                                       withString:@"x" startingAtIndex:0];
    NSDictionary *exact = @{@"x": edge};
    NSDictionary *large = @{@"x": [edge stringByAppendingString:@"x"]};
    verify(RAYNEncode(exact).length == RAYNMessageLimit, "accept exact limit");
    verify(!RAYNEncode(large), "reject oversized messages");
    NSData *untrusted = [NSJSONSerialization dataWithJSONObject:large options:0 error:NULL];
    verify(!RAYNDecode(untrusted), "reject oversized stored preferences");

    JSContext *context = [JSContext new];
    [context evaluateScript:@"globalThis.window = globalThis; window.injected = false;"];
    [context evaluateScript:RAYNInitialScript(@{@"preferences": prefs, @"mode": @"settings"})];
    verify(!context.exception, "parse host initialization");
    verify([[[context evaluateScript:@"window.raynHost.preferences.name"] toString]
            isEqualToString:prefs[@"name"]], "preserve Unicode and quotes");
    verify([[context evaluateScript:@"window.raynHost.preferences.place === null"] toBool],
           "no implicit place");
    verify([[context evaluateScript:@"!window.injected && !window.raynHost.preferences.unexpected"
              " && Object.prototype.hasOwnProperty.call(window.raynHost.preferences, '__proto__')"] toBool],
           "treat strings and special keys as data");
    verify(!context.exception, "host bootstrap has no JavaScript exception");
}

static void testRoles(void) {
    RAYNPage *settings = [RAYNPage new];
    settings.settings = YES;
    RAYNPage *primary = [RAYNPage new];
    primary.primary = YES;
    RAYNPage *secondary = [RAYNPage new];
    for (RAYNPage *page in @[settings, primary, secondary]) {
        verify(RAYNAllowsMessage(page, @"ready"), "new page can register");
        verify(!RAYNAllowsMessage(page, @"save") && !RAYNAllowsMessage(page, @"weather"),
               "no requests before registration");
        page.ready = YES;
        verify(!RAYNAllowsMessage(page, @"ready"), "ignore duplicate registration");
        verify(!RAYNAllowsMessage(page, @42) && !RAYNAllowsMessage(page, @"unknown"),
               "no generic commands");
        verify(RAYNAllowsMessage(page, @"weather") == (page == primary), "only primary sends data");
        for (NSString *action in @[@"save", @"close", @"refresh"]) {
            verify(RAYNAllowsMessage(page, action) == (page == settings), "settings-only action");
        }
        page.failed = YES;
        verify(!RAYNAllowsMessage(page, @"save") && !RAYNAllowsMessage(page, @"weather"),
               "failed pages cannot send requests");
    }
}

static void testSources(void) {
    NSURL *entry = [NSURL fileURLWithPath:@"/Example/RAYN Wallpaper.app/Contents/Resources/Wallpaper/index.html"];
    verify(RAYNIsLocalIndex([NSURL URLWithString:entry.absoluteString], entry), "local entry");
    verify(!RAYNIsLocalIndex([entry URLByAppendingPathComponent:@"other"], entry), "different file");
    for (NSString *suffix in @[@"?x=1", @"#elsewhere"]) {
        NSURL *other = [NSURL URLWithString:[entry.absoluteString stringByAppendingString:suffix]];
        verify(!RAYNIsLocalIndex(other, entry), "no entry overrides");
    }
    verify(!RAYNIsLocalIndex([NSURL URLWithString:@"https://example.org/"], entry), "no remote frames");
    verify(RAYNAllowsCredit(@"https://open-meteo.com/"), "provider credit");
    verify(RAYNAllowsCredit(@"https://creativecommons.org/licenses/by/4.0/"), "license credit");
    verify(!RAYNAllowsCredit(@"https://open-meteo.com/other") && !RAYNAllowsCredit([NSNull null]),
           "no arbitrary URLs");

    // A DOM stub exercises the injected listener. The actual browser owns
    // event.isTrusted and WKContentWorld isolation on a running Mac.
    JSContext *context = [JSContext new];
    [context evaluateScript:
        @"globalThis.window = globalThis; let click, count = 0;"
         "window.addEventListener = (name, listener) => { if (name === 'click') click = listener; };"
         "window.webkit = {messageHandlers: {raynCredit: {postMessage: () => count++}}};"
         "function simulate(trusted, download) {"
           "click({isTrusted: trusted, target: {closest: () => ({href: 'https://open-meteo.com/',"
           "hasAttribute: () => download})}, preventDefault: () => {}});"
         "}"];
    [context evaluateScript:RAYNLinkScript];
    verify([[context evaluateScript:@"simulate(false,false); simulate(true,true); count === 0"] toBool],
           "ignore programmatic clicks and downloads");
    verify([[context evaluateScript:@"simulate(true,false); count === 1"] toBool],
           "one trusted click sends one link");
    verify(!context.exception, "credit listener has no JavaScript exception");
    verify(RAYNDesktopLevel() > CGWindowLevelForKey(kCGDesktopWindowLevelKey) &&
           RAYNDesktopLevel() < CGWindowLevelForKey(kCGDesktopIconWindowLevelKey),
           "desktop level lies below Finder icons");
}

int main(void) {
    @autoreleasepool {
        testPayloads();
        testRoles();
        testSources();
        printf("Wallpaper host: %d checks, %d failures\n", checked, failed);
    }
    return failed ? 1 : 0;
}
