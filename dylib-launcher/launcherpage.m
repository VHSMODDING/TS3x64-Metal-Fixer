// TS3 Launcher Fix — page d'accueil du launcher.
//
// La partie centrale du launcher (launcherWebView, une WebView) affichait la page
// EA « /launcher/home.html » ; les serveurs EA ne répondant plus, il retombe sur
// ses pages locales (StaticPages). On la remplace par notre page d'accueil :
// sondage de la semaine et liens. Les liens cliqués s'ouvrent dans le navigateur.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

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

id TS3LauncherObject(void);   // packs.m

#pragma mark - Téléchargements Mac Exchange

static NSString *TS3UserFolder(NSString *folder) {
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (!documents) return nil;
    NSString *base = [documents stringByAppendingPathComponent:@"Electronic Arts"];
    NSArray *knownNames = @[@"Les Sims 3", @"The Sims 3", @"Die Sims 3", @"Los Sims 3", @"The Sims 3 "];
    NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSetWithArray:knownNames];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:base error:NULL])
        if ([name containsString:@"Sims 3"]) [names addObject:name];
    for (NSString *name in names) {
        NSString *root = [base stringByAppendingPathComponent:name];
        BOOL isDirectory = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:root isDirectory:&isDirectory] && isDirectory)
            return [root stringByAppendingPathComponent:folder];
    }
    return nil;
}

@interface TS3DownloadDelegate : NSObject <NSURLSessionTaskDelegate>
@end
@implementation TS3DownloadDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil); // Les créations ne doivent pas être téléchargées depuis un autre serveur.
}
@end

static void TS3DownloadMessage(BOOL success, NSString *detail) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *lang = NSBundle.mainBundle.preferredLocalizations.firstObject ?: NSLocale.preferredLanguages.firstObject;
        BOOL fr = [lang.lowercaseString hasPrefix:@"fr"];
        NSAlert *alert = [NSAlert new];
        alert.messageText = success ? (fr ? @"Téléchargement terminé" : @"Download complete") : (fr ? @"Téléchargement impossible" : @"Download failed");
        alert.informativeText = detail ?: (fr ? @"Réessaie dans quelques instants." : @"Please try again later.");
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    });
}

static void TS3DownloadExchange(NSString *identifier) {
    NSString *folder = TS3UserFolder(@"Downloads");
    NSString *lang = NSBundle.mainBundle.preferredLocalizations.firstObject ?: NSLocale.preferredLanguages.firstObject;
    BOOL fr = [lang.lowercaseString hasPrefix:@"fr"];
    if (!folder) {
        TS3DownloadMessage(NO, fr ? @"Le dossier de données des Sims 3 est introuvable dans Documents/Electronic Arts." : @"The Sims 3 data folder could not be found in Documents/Electronic Arts.");
        return;
    }
    NSURLComponents *url = [NSURLComponents componentsWithURL:PageBase() resolvingAgainstBaseURL:NO];
    url.queryItems = @[[NSURLQueryItem queryItemWithName:@"exchange_download" value:identifier]];
    NSURL *downloadURL = url.URL;
    if (!downloadURL || ![downloadURL.scheme.lowercaseString isEqualToString:@"https"]) {
        TS3DownloadMessage(NO, nil); return;
    }
    static NSURLSession *session;
    static TS3DownloadDelegate *delegate;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        delegate = [TS3DownloadDelegate new];
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 30;
        config.timeoutIntervalForResource = 120;
        session = [NSURLSession sessionWithConfiguration:config delegate:delegate delegateQueue:nil];
    });
    [[session downloadTaskWithURL:downloadURL completionHandler:^(NSURL *temporary, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        NSDictionary *attributes = temporary ? [NSFileManager.defaultManager attributesOfItemAtPath:temporary.path error:NULL] : nil;
        unsigned long long size = [attributes[NSFileSize] unsignedLongLongValue];
        NSFileHandle *handle = temporary ? [NSFileHandle fileHandleForReadingAtPath:temporary.path] : nil;
        NSData *signature = [handle readDataOfLength:11];
        [handle closeFile];
        const unsigned char expected[] = {7, 0, 0, 0, 'T', 'S', '3', 'P', 'a', 'c', 'k'};
        if (error || http.statusCode != 200 || size < 18 || size > 20ULL * 1024 * 1024 || signature.length != sizeof(expected) || memcmp(signature.bytes, expected, sizeof(expected)) != 0) {
            PageLog(@"Téléchargement Exchange refusé : %@, HTTP %ld, %llu octets", error, (long)http.statusCode, size);
            TS3DownloadMessage(NO, fr ? @"Le fichier reçu est invalide ou le serveur est indisponible." : @"The received file is invalid or the server is unavailable.");
            return;
        }
        NSError *fileError = nil;
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&fileError]) {
            PageLog(@"Dossier Downloads inaccessible : %@", fileError);
            TS3DownloadMessage(NO, fr ? @"Impossible d’écrire dans le dossier Downloads des Sims 3." : @"Cannot write to the Sims 3 Downloads folder."); return;
        }
        NSString *name = [NSString stringWithFormat:@"MacExchange-%@-%@.Sims3Pack", identifier, NSUUID.UUID.UUIDString];
        NSString *destination = [folder stringByAppendingPathComponent:name];
        if (![fm moveItemAtURL:temporary toURL:[NSURL fileURLWithPath:destination] error:&fileError]) {
            PageLog(@"Enregistrement Exchange impossible : %@", fileError);
            TS3DownloadMessage(NO, fr ? @"Impossible d’enregistrer le fichier dans Downloads." : @"Could not save the file to Downloads."); return;
        }
        PageLog(@"Création Exchange enregistrée : %@", destination);
    }] resume];
}

#pragma mark - Liens : ouverture dans le navigateur

@interface TS3PagePolicy : NSObject <WebPolicyDelegate>
@property (weak) id original;
@end

@implementation TS3PagePolicy
- (void)webView:(WebView *)wv decidePolicyForNavigationAction:(NSDictionary *)info request:(NSURLRequest *)req
          frame:(WebFrame *)frame decisionListener:(id<WebPolicyDecisionListener>)listener {
    NSURL *u = req.URL;
    if ([u.scheme isEqualToString:@"ts3launcher"]) {      // boutons de notre page qui pilotent le launcher
        [listener ignore];
        if ([u.host isEqualToString:@"login"]) {
            id l = TS3LauncherObject();
            SEL a = NSSelectorFromString(@"buttonPressed_Authentication:");
            PageLog(@"connexion au compte demandée (launcher %@)", l ? @"trouvé" : @"introuvable");
            if ([l respondsToSelector:a])
                dispatch_async(dispatch_get_main_queue(), ^{ ((void (*)(id, SEL, id))objc_msgSend)(l, a, nil); });
        }
        return;
    }
    BOOL ours = [u.host isEqualToString:PageBase().host] && [u.path hasPrefix:PageBase().path];
    if (ours && [u.scheme.lowercaseString isEqualToString:@"https"] && [req.HTTPMethod.uppercaseString isEqualToString:@"GET"]) {
        NSString *identifier = nil;
        for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:u resolvingAgainstBaseURL:NO].queryItems)
            if ([item.name isEqualToString:@"exchange_download"]) { identifier = item.value; break; }
        if (identifier) {
            [listener ignore];
            NSRegularExpression *valid = [NSRegularExpression regularExpressionWithPattern:@"\\A[a-f0-9]{32}\\z" options:0 error:NULL];
            if ([valid numberOfMatchesInString:identifier options:0 range:NSMakeRange(0, identifier.length)] == 1) TS3DownloadExchange(identifier);
            else TS3DownloadMessage(NO, nil);
            return;
        }
    }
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

// La WebView du launcher ne fournit pas de sélecteur pour les champs fichier.
// Relayer les autres appels au délégué d'origine afin de conserver son interface.
@interface TS3PageUI : NSObject <WebUIDelegate>
@property (weak) id original;
@end

@implementation TS3PageUI
- (void)webView:(WebView *)wv runOpenPanelForFileButtonWithResultListener:(id<WebOpenPanelResultListener>)listener {
    [self webView:wv runOpenPanelForFileButtonWithResultListener:listener allowMultipleFiles:NO];
}
- (void)webView:(WebView *)wv runOpenPanelForFileButtonWithResultListener:(id<WebOpenPanelResultListener>)listener allowMultipleFiles:(BOOL)multiple {
    NSURL *url = wv.mainFrame.dataSource.request.URL;
    BOOL ours = [url.host isEqualToString:PageBase().host] && [url.path hasPrefix:PageBase().path];
    if (!ours) {
        SEL modern = @selector(webView:runOpenPanelForFileButtonWithResultListener:allowMultipleFiles:);
        SEL legacy = @selector(webView:runOpenPanelForFileButtonWithResultListener:);
        if ([self.original respondsToSelector:modern])
            [self.original webView:wv runOpenPanelForFileButtonWithResultListener:listener allowMultipleFiles:multiple];
        else if ([self.original respondsToSelector:legacy])
            [self.original webView:wv runOpenPanelForFileButtonWithResultListener:listener];
        else [listener cancel];
        return;
    }
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = multiple;
    NSString *selection = [wv stringByEvaluatingJavaScriptFromString:@"window.ts3FileSelection || ''"];
    NSString *folder = [selection isEqualToString:@"pack"] ? @"Exports" : @"Screenshots";
    NSString *directory = TS3UserFolder(folder);
    BOOL isDirectory = NO;
    if (directory && [[NSFileManager defaultManager] fileExistsAtPath:directory isDirectory:&isDirectory] && isDirectory)
        panel.directoryURL = [NSURL fileURLWithPath:directory isDirectory:YES];
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK) {
            NSMutableArray *paths = [NSMutableArray array];
            for (NSURL *file in panel.URLs) [paths addObject:file.path];
            [listener chooseFilenames:paths];
        } else [listener cancel];
    }];
}
- (BOOL)respondsToSelector:(SEL)s { return [super respondsToSelector:s] || [self.original respondsToSelector:s]; }
- (id)forwardingTargetForSelector:(SEL)s { return self.original; }
@end

static TS3PageUI *gPageUI;

static void TakeOverLinks(WebView *v) {
    if (![v.UIDelegate isKindOfClass:TS3PageUI.class]) {
        if (!gPageUI) gPageUI = [TS3PageUI new];
        gPageUI.original = v.UIDelegate;
        v.UIDelegate = gPageUI;
    }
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
