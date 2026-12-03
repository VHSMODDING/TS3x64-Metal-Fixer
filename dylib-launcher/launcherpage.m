// TS3 Launcher Fix — page d'accueil du launcher.
//
// La partie centrale du launcher (launcherWebView, une WebView) affichait la page
// EA « /launcher/home.html » ; les serveurs EA ne répondant plus, il retombe sur
// ses pages locales (StaticPages). On la remplace par notre page d'accueil :
// sondage de la semaine et liens. Les liens cliqués s'ouvrent dans le navigateur.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

// L'adresse de la page vient de page_url.h, fichier local non versionné (voir .gitignore) :
//   #define TS3_PAGE_KEY 0x5A + static const unsigned char TS3_PAGE_BYTES[] = { URL XOR clé }
// Sans ce fichier, la page d'accueil d'origine du launcher est conservée.
#if __has_include("page_url.h")
#include "page_url.h"
#endif
static NSString *kPage;
static void DecodePage(void) {
#ifdef TS3_PAGE_KEY
    volatile unsigned char key = TS3_PAGE_KEY;   // volatile : empêche le compilateur de précalculer l'adresse en clair
    char buf[sizeof(TS3_PAGE_BYTES) + 1];
    for (size_t i = 0; i < sizeof(TS3_PAGE_BYTES); i++) buf[i] = (char)(TS3_PAGE_BYTES[i] ^ key);
    buf[sizeof(TS3_PAGE_BYTES)] = 0;
    kPage = @(buf);
#endif
}
static NSURL *PageBase(void) { return kPage ? [NSURL URLWithString:kPage] : nil; }

static void PageLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void PageLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/TS3LauncherFix.log"];
    NSString *line = [NSString stringWithFormat:@"%@ [accueil] %@\n", [NSDate date], msg];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:p];
    if (!h) return;
    [h seekToEndOfFile]; [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile];
}

static NSURL *OurPage(void) {
    NSString *l = NSBundle.mainBundle.preferredLocalizations.firstObject ?: NSLocale.preferredLanguages.firstObject;
    return [NSURL URLWithString:[kPage stringByAppendingFormat:@"?lang=%@", [l.lowercaseString hasPrefix:@"fr"] ? @"fr" : @"en"]];
}

static BOOL IsLauncherView(WebView *v) {
    return v && [NSStringFromClass(v.class) isEqualToString:@"launcherWebView"];
}

// Pages EA à remplacer : /launcher/*.html sur le serveur EA, ou pages locales StaticPages.
static BOOL ShouldReplace(NSURL *u) {
    if (!u || !kPage || [u.host isEqualToString:PageBase().host]) return NO;
    if ([u.path hasPrefix:@"/launcher/"]) return YES;
    if (u.isFileURL && [u.path containsString:@"StaticPages"]) return YES;
    return NO;
}

#pragma mark - Liens : ouverture dans le navigateur

@interface TS3PagePolicy : NSObject <WebPolicyDelegate>
@property (weak) id original;
@end

@implementation TS3PagePolicy
- (void)webView:(WebView *)wv decidePolicyForNavigationAction:(NSDictionary *)info request:(NSURLRequest *)req
          frame:(WebFrame *)frame decisionListener:(id<WebPolicyDecisionListener>)listener {
    NSURL *u = req.URL;
    BOOL ours = [u.host isEqualToString:PageBase().host] && [u.path hasPrefix:PageBase().path];
    if ([info[WebActionNavigationTypeKey] intValue] == WebNavigationTypeLinkClicked && !ours) {
        [NSWorkspace.sharedWorkspace openURL:u];
        [listener ignore];
        return;
    }
    if (ours) { [listener use]; return; }
    if ([self.original respondsToSelector:_cmd])
        [self.original webView:wv decidePolicyForNavigationAction:info request:req frame:frame decisionListener:listener];
    else [listener use];
}
- (void)webView:(WebView *)wv decidePolicyForNewWindowAction:(NSDictionary *)info request:(NSURLRequest *)req
   newFrameName:(NSString *)name decisionListener:(id<WebPolicyDecisionListener>)listener {
    [NSWorkspace.sharedWorkspace openURL:req.URL];
    [listener ignore];
}
- (BOOL)respondsToSelector:(SEL)s { return [super respondsToSelector:s] || [self.original respondsToSelector:s]; }
- (id)forwardingTargetForSelector:(SEL)s { return self.original; }
@end

static TS3PagePolicy *gPolicy;

static void TakeOverLinks(WebView *v) {
    if ([v.policyDelegate isKindOfClass:TS3PagePolicy.class]) return;
    // déjà relayé par le délégué de la page Extensions (qui garde le nôtre derrière lui) : ne pas reboucler
    if ([NSStringFromClass([v.policyDelegate class]) isEqualToString:@"TS3PacksPolicy"]) return;
    if (!gPolicy) gPolicy = [TS3PagePolicy new];
    gPolicy.original = v.policyDelegate;
    v.policyDelegate = gPolicy;
}

#pragma mark - Chargements

static void (*gOrigLoadRequest)(id, SEL, NSURLRequest *);
// Appelé par packs.m quand on quitte la liste des extensions par « Bienvenue ».
void TS3ShowHomePage(WebView *v) {
    if (!kPage || !v || !gOrigLoadRequest) return;
    TakeOverLinks(v);
    gOrigLoadRequest(v.mainFrame, @selector(loadRequest:), [NSURLRequest requestWithURL:OurPage()]);
}

extern CFAbsoluteTime gPacksHoldUntil;   // packs.m : liste des extensions en cours d'ouverture
static void FixLoadRequest(WebFrame *frame, SEL sel, NSURLRequest *req) {
    WebView *v = frame.webView;
    if (frame == v.mainFrame && IsLauncherView(v) && ShouldReplace(req.URL) && CFAbsoluteTimeGetCurrent() < gPacksHoldUntil) {
        PageLog(@"%@ ignorée (liste des extensions)", req.URL);
        return;
    }
    if (frame == v.mainFrame && IsLauncherView(v) && ShouldReplace(req.URL)) {
        PageLog(@"%@ -> %@", req.URL, OurPage());
        TakeOverLinks(v);
        req = [NSURLRequest requestWithURL:OurPage() cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    }
    gOrigLoadRequest(frame, sel, req);
}

static void (*gOrigLoadHTML)(id, SEL, NSString *, NSURL *);
static void FixLoadHTML(WebFrame *frame, SEL sel, NSString *html, NSURL *base) {
    WebView *v = frame.webView;
    if (frame == v.mainFrame && IsLauncherView(v) && (!base || ShouldReplace(base)) && CFAbsoluteTimeGetCurrent() < gPacksHoldUntil) return;
    if (frame == v.mainFrame && IsLauncherView(v) && (!base || ShouldReplace(base))) {
        PageLog(@"page HTML locale (%@) -> %@", base, OurPage());
        TakeOverLinks(v);
        gOrigLoadRequest(frame, @selector(loadRequest:), [NSURLRequest requestWithURL:OurPage()]);
        return;
    }
    gOrigLoadHTML(frame, sel, html, base);
}

__attribute__((constructor))
static void TS3LauncherPageInit(void) {
    DecodePage();
    if (!kPage) return;
    Class wf = objc_getClass("WebFrame");
    Method m1 = wf ? class_getInstanceMethod(wf, @selector(loadRequest:)) : NULL;
    Method m2 = wf ? class_getInstanceMethod(wf, @selector(loadHTMLString:baseURL:)) : NULL;
    if (m1) { gOrigLoadRequest = (void *)method_getImplementation(m1); method_setImplementation(m1, (IMP)FixLoadRequest); }
    if (m1 && m2) { gOrigLoadHTML = (void *)method_getImplementation(m2); method_setImplementation(m2, (IMP)FixLoadHTML); }
    PageLog(@"crochets page d'accueil : loadRequest=%d loadHTMLString=%d", m1 != NULL, m2 != NULL);
}
