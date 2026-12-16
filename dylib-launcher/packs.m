// TS3 Launcher Fix — choix des extensions à charger.
//
// Le jeu charge chaque pack (EPxx / SPxx) qu'il trouve dans « The Sims 3 Packs »,
// le dossier voisin de Sims3Launcher.app. Pour qu'un pack ne soit pas chargé, on
// déplace son dossier dans « The Sims 3 Packs/DisabledExtensions » (le jeu ne
// cherche que « The Sims 3 Packs/EPxx » et « …/SPxx ») ; pour le
// réactiver, on le remet. Rien n'est supprimé ni modifié.
//
// Interface : un bouton « Extensions… » dans la fenêtre du launcher et un menu
// « Extensions… » (⌘E) ouvrent une fenêtre de cases à cocher.

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static BOOL PacksFrench(void) {
    NSString *l = NSBundle.mainBundle.preferredLocalizations.firstObject
                   ?: NSLocale.preferredLanguages.firstObject;
    return [l.lowercaseString hasPrefix:@"fr"];
}
static NSString *T(NSString *fr, NSString *en) { return PacksFrench() ? fr : en; }

static void PacksLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void PacksLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/TS3LauncherFix.log"];
    NSString *line = [NSString stringWithFormat:@"%@ [extensions] %@\n", [NSDate date], msg];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:p];
    if (!h) { [line writeToFile:p atomically:NO encoding:NSUTF8StringEncoding error:NULL]; return; }
    [h seekToEndOfFile]; [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile];
}

static NSString *PacksDir(void) {
    return [NSBundle.mainBundle.bundlePath.stringByDeletingLastPathComponent
            stringByAppendingPathComponent:@"The Sims 3 Packs"];
}
static NSString *DisabledDir(void) {
    return [PacksDir() stringByAppendingPathComponent:@"DisabledExtensions"];
}

static NSString *PackName(NSString *code) {
    BOOL fr = PacksFrench();
    NSArray *eps = fr ? @[@"Destination Aventure", @"Ambitions", @"Accès VIP", @"Générations",
                          @"Animaux & Cie", @"Showtime", @"Super-pouvoirs", @"Saisons",
                          @"University", @"Île de Rêve", @"En route vers le futur"]
                      : @[@"World Adventures", @"Ambitions", @"Late Night", @"Generations",
                          @"Pets", @"Showtime", @"Supernatural", @"Seasons",
                          @"University Life", @"Island Paradise", @"Into the Future"];
    NSArray *sps = fr ? @[@"Inspiration Loft", @"Accélérateur", @"Détente au Soleil",
                          @"Vie Citadine", @"Suite de Rêve", @"Délices Sucrés de Katy Perry",
                          @"Diesel", @"Rétro (70, 80, 90)", @"Cinéma"]
                      : @[@"High-End Loft Stuff", @"Fast Lane Stuff", @"Outdoor Living Stuff",
                          @"Town Life Stuff", @"Master Suite Stuff", @"Katy Perry Sweet Treats",
                          @"Diesel Stuff", @"70s, 80s, & 90s Stuff", @"Movie Stuff"];
    NSInteger n = [code substringFromIndex:2].integerValue;
    NSArray *list = [code hasPrefix:@"EP"] ? eps : sps;
    return (n >= 1 && n <= (NSInteger)list.count) ? list[n - 1] : code;
}

static BOOL IsPackCode(NSString *s) {
    if (s.length != 4 || !([s hasPrefix:@"EP"] || [s hasPrefix:@"SP"])) return NO;
    NSCharacterSet *d = NSCharacterSet.decimalDigitCharacterSet;
    return [d characterIsMember:[s characterAtIndex:2]] && [d characterIsMember:[s characterAtIndex:3]];
}

// code -> activé ?
static NSDictionary<NSString *, NSNumber *> *InstalledPacks(void) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *f in [fm contentsOfDirectoryAtPath:DisabledDir() error:NULL]) if (IsPackCode(f)) m[f] = @NO;
    for (NSString *f in [fm contentsOfDirectoryAtPath:PacksDir() error:NULL]) if (IsPackCode(f)) m[f] = @YES;
    return m;
}

static BOOL GameRunning(void) {
    for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
        if ([a.executableURL.lastPathComponent isEqualToString:@"The Sims 3"]) return YES;
    return NO;
}

// Déplace un pack ; renvoie un message d'erreur ou nil.
static NSString *MovePack(NSString *code, BOOL enable) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *from = [(enable ? DisabledDir() : PacksDir()) stringByAppendingPathComponent:code];
    NSString *toDir = enable ? PacksDir() : DisabledDir();
    NSString *to = [toDir stringByAppendingPathComponent:code];
    if (![fm fileExistsAtPath:from]) return nil;           // déjà dans l'état voulu
    if ([fm fileExistsAtPath:to]) return [NSString stringWithFormat:T(@"%@ existe déjà dans les deux dossiers.", @"%@ exists in both folders."), code];
    NSError *e = nil;
    if (![fm createDirectoryAtPath:toDir withIntermediateDirectories:YES attributes:nil error:&e] ||
        ![fm moveItemAtPath:from toPath:to error:&e])
        return [NSString stringWithFormat:@"%@ : %@", code, e.localizedDescription];
    PacksLog(@"%@ %@", code, enable ? @"activé" : @"désactivé");
    return nil;
}

#pragma mark - Fenêtre

// La liste s'affiche dans le panneau central du launcher (sa WebView), en HTML local.
// Les boutons de la page naviguent vers ts3packs://… ; un délégué de navigation intercepte
// ces adresses (puis passe la main au délégué d'origine pour tout le reste).

static __weak id gLauncherObj;          // instance SIMS3Launcher (cible des boutons du menu)
id TS3LauncherObject(void) { return gLauncherObj; }

static WebView *FindLauncherWebView(NSView *v) {
    if ([NSStringFromClass(v.class) isEqualToString:@"launcherWebView"]) return (WebView *)v;
    for (NSView *sub in v.subviews) { WebView *w = FindLauncherWebView(sub); if (w) return w; }
    return nil;
}

static NSString *Esc(NSString *s) {
    return [[[s stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"]
             stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"]
             stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
}

static NSString *PacksHTML(NSString *message, BOOL error, NSNumber *force) {
    NSDictionary *st = InstalledPacks();
    NSArray *codes = [st.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableString *ep = [NSMutableString string], *sp = [NSMutableString string];
    for (NSString *c in codes) {
        NSMutableString *col = [c hasPrefix:@"EP"] ? ep : sp;
        BOOL on = force ? force.boolValue : [st[c] boolValue];
        [col appendFormat:@"<label><input type=checkbox name=on value=\"%@\"%@> %@</label>"
                           "<input type=hidden name=all value=\"%@\">", c, on ? @" checked" : @"", Esc(PackName(c)), c];
    }
    if (!ep.length) [ep appendString:T(@"<p class=none>(aucune)</p>", @"<p class=none>(none)</p>")];
    if (!sp.length) [sp appendString:T(@"<p class=none>(aucun)</p>", @"<p class=none>(none)</p>")];
    NSString *msg = message.length ? [NSString stringWithFormat:@"<p class=\"msg%@\">%@</p>", error ? @" err" : @"", Esc(message)] : @"";
    return [NSString stringWithFormat:@
        "<!DOCTYPE html><html><head><meta charset=utf-8><style>"
        "a.btn{text-decoration:none;display:inline-block;font:inherit;padding:6px 12px;border-radius:6px;border:2px solid #2e4f9a;"
        "background:linear-gradient(#a8c4ff,#6f95ea);color:#0d1f45}"
        "*{box-sizing:border-box;margin:0;padding:0}"
        "html,body{width:584px;height:530px;overflow:hidden}"
        "body{padding:10px;background:#4a5f96;font:13px/1.35 'Helvetica Neue',Helvetica,Arial,sans-serif;color:#10203f}"
        ".panel{height:510px;display:flex;flex-direction:column;padding:14px 16px;background:linear-gradient(#e4ecfc,#c9d8f6);"
        "border:3px solid #2e4f9a;border-radius:10px;box-shadow:inset 0 0 0 2px #9fb9ec}"
        "h1{font-size:17px;color:#1d3f8f;margin-bottom:4px}"
        ".intro{font-size:11px;color:#3b4d78;margin-bottom:10px}"
        ".cols{display:flex;gap:18px;flex:1;min-height:0}"
        ".col{flex:1;overflow:auto}"
        "h2{font-size:14px;color:#1d3f8f;margin-bottom:6px}"
        "label{display:block;padding:3px 0;cursor:pointer}"
        "input{margin-right:6px;vertical-align:-1px}"
        ".none{color:#3b4d78}"
        ".bar{display:flex;gap:8px;margin-top:10px;align-items:center}"
        ".bar span{flex:1}"
        "button{font:inherit;padding:6px 12px;border-radius:6px;border:2px solid #2e4f9a;"
        "background:linear-gradient(#a8c4ff,#6f95ea);color:#0d1f45;cursor:pointer}"
        "button.main{font-weight:bold}"
        ".msg{margin-top:8px;font-weight:bold;color:#2d7a1f}.msg.err{color:#a3261b}"
        "</style></head><body><form class=panel method=get action=\"ts3packs://apply\">"
        "<h1>%@</h1><p class=intro>%@</p>"
        "<div class=cols><div class=col><h2>%@</h2>%@</div><div class=col><h2>%@</h2>%@</div></div>"
        "%@"
        "<div class=bar><a class=btn href=\"ts3packs://check?v=1\">%@</a>"
        "<a class=btn href=\"ts3packs://check?v=0\">%@</a>"
        "<span></span><button class=main type=submit>%@</button></div>"
        "</form></body></html>",
        T(@"Extensions à charger", @"Packs to load"),
        T(@"Décoche les packs que le jeu ne doit pas charger. Leurs dossiers sont seulement déplacés dans « The Sims 3 Packs/DisabledExtensions », rien n'est supprimé. Une partie qui utilise un pack désactivé peut perdre ce contenu : réactive-le avant de la charger.",
          @"Uncheck the packs the game should not load. Their folders are only moved to “The Sims 3 Packs/DisabledExtensions”; nothing is deleted. A save that uses a disabled pack may lose that content: enable it again before loading it."),
        T(@"Extensions", @"Expansion packs"), ep, T(@"Kits", @"Stuff packs"), sp, msg,
        T(@"Tout cocher", @"Check all"), T(@"Tout décocher", @"Uncheck all"), T(@"Appliquer", @"Apply")];
}

@interface TS3PacksPolicy : NSObject <WebPolicyDelegate>
@property (weak) id original;
@end

@interface TS3PacksController : NSObject
@property (weak) WebView *webView;
+ (instancetype)shared;
- (void)show:(id)sender;
- (void)render:(NSString *)message error:(BOOL)error;
- (void)render:(NSString *)message error:(BOOL)error force:(NSNumber *)force;
- (void)handle:(NSURL *)url;
@end

@implementation TS3PacksPolicy
- (void)webView:(WebView *)wv decidePolicyForNavigationAction:(NSDictionary *)info request:(NSURLRequest *)req
          frame:(WebFrame *)frame decisionListener:(id<WebPolicyDecisionListener>)listener {
    int nav = [info[WebActionNavigationTypeKey] intValue];
    BOOL user = nav == WebNavigationTypeLinkClicked || nav == WebNavigationTypeFormSubmitted || nav == WebNavigationTypeFormResubmitted;
    if ([req.URL.scheme isEqualToString:@"about"] && !user) { [listener use]; return; }   // chargement de la liste elle-même
    if ([req.URL.scheme isEqualToString:@"ts3packs"]) {
        [listener ignore];
        NSURL *u = req.URL;
        dispatch_async(dispatch_get_main_queue(), ^{ [TS3PacksController.shared handle:u]; });
        return;
    }
    if ([self.original respondsToSelector:_cmd])
        [self.original webView:wv decidePolicyForNavigationAction:info request:req frame:frame decisionListener:listener];
    else [listener use];
}
- (BOOL)respondsToSelector:(SEL)s { return [super respondsToSelector:s] || [self.original respondsToSelector:s]; }
- (id)forwardingTargetForSelector:(SEL)s { return self.original; }
@end

CFAbsoluteTime gPacksHoldUntil;
void TS3ShowHomePage(WebView *v);   // launcherpage.m

// Flèche et cadre blanc de la section ouverte. Le launcher les place avec highlightButton:, qui ne remet en état
// normal que ses quatre boutons : on s'occupe du nôtre.
static __weak NSView *gPacksButton;
static BOOL gPacksSelected;
static void (*gOrigHighlight)(id, SEL, id);

static id LauncherIvar(const char *name) {
    id l = gLauncherObj;
    Ivar iv = l ? class_getInstanceVariable([l class], name) : NULL;
    return iv ? object_getIvar(l, iv) : nil;
}
// Image d'un bouton du menu : Button2 = section ouverte, Button1 = normal.
static void ApplyMenuImage(NSView *b, BOOL on) {
    NSImage *img = LauncherIvar(on ? "Button2" : "Button1");
    if ([img isKindOfClass:NSImage.class] && [b isKindOfClass:NSImageView.class]) { ((NSImageView *)b).image = img; [b setNeedsDisplay:YES]; }
}
static void FixHighlight(id self, SEL sel, id button) {
    gOrigHighlight(self, sel, button);
    NSView *b = gPacksButton;
    gPacksSelected = b && button == b;
    if (b && !gPacksSelected) ApplyMenuImage(b, NO);
}
static void HighlightMenuButton(id button) {
    id l = gLauncherObj;
    if (gOrigHighlight && l && [button isKindOfClass:NSImageView.class])
        ((void (*)(id, SEL, id))objc_msgSend)(l, NSSelectorFromString(@"highlightButton:"), button);
}

// « Bienvenue » ne recharge rien si le launcher croit déjà y être : on quitte la liste des extensions nous-mêmes.
static BOOL gInShow;
static void (*gOrigWelcome)(id, SEL, id);
static void FixWelcome(id self, SEL sel, id sender) {
    gOrigWelcome(self, sel, sender);
    if (gInShow) return;   // appel venant de l'ouverture de la liste
    gPacksHoldUntil = 0;
    if (gPacksSelected) HighlightMenuButton(LauncherIvar("ButtonWelcome"));   // le launcher croit y être déjà : il ne bouge pas la flèche
    for (NSWindow *w in NSApp.windows) {
        WebView *v = FindLauncherWebView(w.contentView);
        NSURL *cur = v.mainFrame.dataSource.request.URL;
        if (v && [cur.absoluteString isEqualToString:@"about:blank"]) { PacksLog(@"retour à l'accueil"); TS3ShowHomePage(v); }
    }
}
static void HookWelcome(id launcher) {
    static BOOL done; if (done || !launcher) return;
    Method m = class_getInstanceMethod([launcher class], NSSelectorFromString(@"buttonPressed_Welcome:"));
    if (!m) return;
    done = YES;
    gOrigWelcome = (void *)method_getImplementation(m);
    method_setImplementation(m, (IMP)FixWelcome);
    Method h = class_getInstanceMethod([launcher class], NSSelectorFromString(@"highlightButton:"));
    if (h) { gOrigHighlight = (void *)method_getImplementation(h); method_setImplementation(h, (IMP)FixHighlight); }
}

@implementation TS3PacksController {
    TS3PacksPolicy *_policy;
}

+ (instancetype)shared { static TS3PacksController *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = [self new]; }); return c; }

- (void)render:(NSString *)message error:(BOOL)error { [self render:message error:error force:nil]; }
- (void)render:(NSString *)message error:(BOOL)error force:(NSNumber *)force {
    WebView *wv = self.webView;
    if (!wv) return;
    if (![wv.policyDelegate isKindOfClass:TS3PacksPolicy.class]) {
        if (!_policy) _policy = [TS3PacksPolicy new];
        _policy.original = wv.policyDelegate;   // peut être le délégué de la page d'accueil : on le garde en relais
        wv.policyDelegate = _policy;
    }
    PacksLog(@"affichage de la liste");
    [wv.mainFrame loadHTMLString:PacksHTML(message, error, force) baseURL:[NSURL URLWithString:@"about:blank"]];
}

- (void)show:(id)sender {
    PacksLog(@"bouton Extensions cliqué");
    gPacksHoldUntil = CFAbsoluteTimeGetCurrent() + 2.5;   // ignorer les rechargements du launcher pendant l'ouverture
    // Revenir sur l'onglet du panneau central (comme « Bienvenue »), puis y afficher la liste.
    id launcher = gLauncherObj;
    SEL welcome = NSSelectorFromString(@"buttonPressed_Welcome:");
    if (launcher && [launcher respondsToSelector:welcome]) {
        id btn = nil;
        @try { btn = [launcher valueForKey:@"ButtonWelcome"]; } @catch (__unused id e) {}
        gInShow = YES;
        ((void (*)(id, SEL, id))objc_msgSend)(launcher, welcome, btn);
        gInShow = NO;
    }
    HighlightMenuButton(gPacksButton);
    for (NSWindow *w in NSApp.windows) { WebView *v = FindLauncherWebView(w.contentView); if (v) { self.webView = v; break; } }
    if (!self.webView) { PacksLog(@"panneau central introuvable"); return; }
    // le clic sur « Bienvenue » relance la page d'accueil : on passe juste après
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self render:nil error:NO];
    });
    // filet : si le launcher a rechargé sa page entre-temps, on réaffiche la liste
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSURL *cur = self.webView.mainFrame.dataSource.request.URL ?: self.webView.mainFrame.provisionalDataSource.request.URL;
        PacksLog(@"page affichée : %@", cur);
        if (cur && ![cur.absoluteString isEqualToString:@"about:blank"]) [self render:nil error:NO];
    });
}

- (void)handle:(NSURL *)url {
    NSArray<NSURLQueryItem *> *items = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems;
    if ([url.host isEqualToString:@"check"]) {          // Tout cocher / Tout décocher (sans JavaScript)
        BOOL v = [[items.firstObject value] isEqualToString:@"1"];
        [self render:nil error:NO force:@(v)];
        return;
    }
    if (![url.host isEqualToString:@"apply"]) return;
    if (GameRunning()) { [self render:T(@"Quitte Les Sims 3 avant de changer les extensions.", @"Quit The Sims 3 before changing packs.") error:YES]; return; }
    NSMutableSet *on = [NSMutableSet set]; NSMutableArray *all = [NSMutableArray array];
    for (NSURLQueryItem *it in items) {
        if ([it.name isEqualToString:@"on"] && it.value) [on addObject:it.value];
        if ([it.name isEqualToString:@"all"] && it.value) [all addObject:it.value];
    }
    NSMutableArray *errors = [NSMutableArray array];
    for (NSString *code in all) {
        if (!IsPackCode(code)) continue;
        NSString *e = MovePack(code, [on containsObject:code]);
        if (e) [errors addObject:e];
    }
    if (errors.count) PacksLog(@"erreurs : %@", errors);
    [self render:errors.count ? [errors componentsJoinedByString:@" · "]
                              : T(@"C'est enregistré. Les changements s'appliquent au prochain lancement du jeu.", @"Saved. Changes apply the next time the game starts.")
           error:errors.count > 0];
}
@end

#pragma mark - Bouton et menu

static void AddMenuItem(void) {
    static BOOL added;
    NSMenu *main = NSApp.mainMenu;
    if (added || !main) return;
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:T(@"Extensions…", @"Packs…")
                                                  action:@selector(show:) keyEquivalent:@"e"];
    item.target = TS3PacksController.shared;
    NSMenu *appMenu = main.itemArray.firstObject.submenu;
    if (appMenu) {
        [appMenu insertItem:NSMenuItem.separatorItem atIndex:1];
        [appMenu insertItem:item atIndex:2];
        added = YES;
    }
}

// Cherche une vue (bouton ou texte) portant l'un des titres donnés.
static NSView *FindTitled(NSView *v, NSArray<NSString *> *titles) {
    NSString *t = nil;
    if ([v isKindOfClass:NSButton.class]) t = ((NSButton *)v).title;
    else if ([v isKindOfClass:NSTextField.class]) t = ((NSTextField *)v).stringValue;
    if (t && [titles containsObject:t]) return v;
    for (NSView *sub in v.subviews) { NSView *f = FindTitled(sub, titles); if (f) return f; }
    return nil;
}

// Copie conforme d'une vue du launcher (même classe, même cellule, mêmes images).
static NSView *CloneView(NSView *v) {
    NSError *e = nil;
    NSData *d = [NSKeyedArchiver archivedDataWithRootObject:v requiringSecureCoding:NO error:&e];
    if (!d) { PacksLog(@"clonage impossible (%@) : %@", v.class, e); return nil; }
    NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:d error:&e];
    u.requiresSecureCoding = NO;
    NSView *c = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
    [u finishDecoding];
    return c;
}

static void SetTitleAndAction(NSView *c, NSString *title, id target, SEL action) {
    NSView *label = FindTitled(c, @[@"Contenu installé", @"Installed Content"]) ?: c;
    if ([label isKindOfClass:NSButton.class]) ((NSButton *)label).title = title;
    else if ([label isKindOfClass:NSTextField.class]) ((NSTextField *)label).stringValue = title;
    if ([c isKindOfClass:NSControl.class]) { ((NSControl *)c).target = target; ((NSControl *)c).action = action; }
    if (label != c && [label isKindOfClass:NSControl.class]) { ((NSControl *)label).target = target; ((NSControl *)label).action = action; }
}

static NSButton *MakeButton(NSString *title, id target, SEL action) {
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    b.bezelStyle = NSBezelStyleRounded;
    [b sizeToFit];
    return b;
}

@interface TS3KofiOpener : NSObject
+ (void)open:(id)sender;
@end
@implementation TS3KofiOpener
+ (void)open:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://ko-fi.com/vhsmodding"]];
}
@end

static BOOL gButtonAdded;
static BOOL gPackSelect;
static void DumpViews(NSView *v, NSView *root, int depth, NSMutableString *out) {
    NSString *t = @"";
    if ([v isKindOfClass:NSButton.class]) t = [NSString stringWithFormat:@" titre=« %@ » image=%@ cell=%@ action=%@", ((NSButton *)v).title, ((NSButton *)v).image.name, [((NSButton *)v).cell class], NSStringFromSelector(((NSButton *)v).action)];
    else if ([v isKindOfClass:NSTextField.class]) t = [NSString stringWithFormat:@" texte=« %@ »", ((NSTextField *)v).stringValue];
    else if ([v isKindOfClass:NSImageView.class]) t = [NSString stringWithFormat:@" image=%@", ((NSImageView *)v).image.name];
    [out appendFormat:@"%*s%@ %@%@\n", depth * 2, "", v.class, NSStringFromRect([v convertRect:v.bounds toView:root]), t];
    for (NSView *sub in v.subviews) DumpViews(sub, root, depth + 1, out);
}
// Boutons du menu de gauche : SkinnedButton (NSImageView maison, texte via setButtonText:).
static void CollectSkinned(NSView *v, NSMutableArray *out) {
    if ([NSStringFromClass(v.class) isEqualToString:@"SkinnedButton"] && NSWidth(v.frame) > 120) [out addObject:v];
    for (NSView *sub in v.subviews) CollectSkinned(sub, out);
}

// Recopie les variables d'instance de SkinnedButton (habillage, décalage, etc.), sauf le suivi souris et le texte.
static void CopySkinIvars(id src, id dst) {
    unsigned n = 0;
    Ivar *iv = class_copyIvarList(object_getClass(src), &n);
    for (unsigned k = 0; k < n; k++) {
        NSString *name = @(ivar_getName(iv[k]));
        if ([name isEqualToString:@"trackingRect"] || [name isEqualToString:@"legend"] ||
            [name isEqualToString:@"inside"] || [name isEqualToString:@"selected"]) continue;
        const char *type = ivar_getTypeEncoding(iv[k]);
        if (type[0] == '@') object_setIvar(dst, iv[k], object_getIvar(src, iv[k]));
        else {
            NSUInteger size = 0; NSGetSizeAndAlignment(type, &size, NULL);
            ptrdiff_t off = ivar_getOffset(iv[k]);
            memcpy((char *)(__bridge void *)dst + off, (char *)(__bridge void *)src + off, size);
        }
    }
    free(iv);
}

static void AddButtonToWindow(NSWindow *w) {
    if (gButtonAdded || !w || [w isKindOfClass:NSPanel.class]) return;
    NSView *cv = w.contentView;
    if (cv.frame.size.width < 500) return;               // pas la fenêtre principale
    NSMutableArray<NSView *> *menu = [NSMutableArray array];
    CollectSkinned(cv, menu);
    if (menu.count < 2) return;                          // menu pas encore construit : on réessaiera
    [menu sortUsingComparator:^NSComparisonResult(NSView *a, NSView *b) {
        CGFloat ya = [a convertRect:a.bounds toView:cv].origin.y, yb = [b convertRect:b.bounds toView:cv].origin.y;
        return ya < yb ? NSOrderedAscending : ya > yb ? NSOrderedDescending : NSOrderedSame; }];
    NSView *last = menu[0], *above = menu[1];            // « Contenu installé » = le plus bas (repère non retourné)
    NSView *parent = last.superview;
    NSRect r = last.frame;
    CGFloat pitch = fabs(NSMinY(above.frame) - NSMinY(r));
    CGFloat step = parent.isFlipped ? pitch : -pitch;
    gLauncherObj = ((NSControl *)last).target;
    HookWelcome(gLauncherObj);
    PacksLog(@"modèle %@ cadre %@ pas %.0f action=%@ cible=%@", last.class, NSStringFromRect(r), pitch,
             NSStringFromSelector(((NSControl *)last).action), [((NSControl *)last).target class]);

    NSMutableArray *entries = [NSMutableArray array];
    if (gPackSelect) [entries addObject:@[T(@"Extensions", @"Packs"), TS3PacksController.shared, NSStringFromSelector(@selector(show:))]];
    [entries addObject:@[T(@"Soutenez-moi", @"Support me"), TS3KofiOpener.class, NSStringFromSelector(@selector(open:))]];

    NSInteger i = 1;
    CGFloat lowest = NSMinY(r);
    for (NSArray *e in entries) {
        NSView *c = CloneView(last);
        NSRect f = NSOffsetRect(r, 0, step * i++);
        if (!c) { c = MakeButton(e[0], e[1], NSSelectorFromString(e[2])); }
        else {
            if ([c respondsToSelector:@selector(setImage:)]) ((NSImageView *)c).image = [NSImage imageNamed:@"BigButton1"] ?: ((NSImageView *)last).image;
            if ([c respondsToSelector:NSSelectorFromString(@"setButtonText:")])
                ((void (*)(id, SEL, id))objc_msgSend)(c, NSSelectorFromString(@"setButtonText:"), e[0]);
            ((NSControl *)c).target = e[1]; ((NSControl *)c).action = NSSelectorFromString(e[2]);
        }
        c.frame = f;
        lowest = MIN(lowest, NSMinY(f));
        [parent addSubview:c positioned:NSWindowAbove relativeTo:nil];
        if (e[1] == TS3PacksController.shared) gPacksButton = c;
        if ([c isKindOfClass:last.class]) {
            CopySkinIvars(last, c);
            if ([c respondsToSelector:NSSelectorFromString(@"setButtonText:")])
                ((void (*)(id, SEL, id))objc_msgSend)(c, NSSelectorFromString(@"setButtonText:"), e[0]);
            ((NSControl *)c).target = e[1]; ((NSControl *)c).action = NSSelectorFromString(e[2]);
            if ([c respondsToSelector:NSSelectorFromString(@"redraw")])
                ((void (*)(id, SEL))objc_msgSend)(c, NSSelectorFromString(@"redraw"));
            [c setNeedsDisplay:YES];
            // Le launcher finit d'habiller ses boutons après coup : on recopie l'habillage pendant quelques secondes.
            NSString *title = e[0]; id target = e[1]; SEL action = NSSelectorFromString(e[2]);
            __weak NSView *wc = c, *wl = last;
            for (double t = 0.3; t <= 6.0; t *= 1.6)
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    NSView *cc = wc, *ll = wl;
                    if (!cc || !ll) return;
                    CopySkinIvars(ll, cc);
                    // pas l'image de « Contenu installé » : elle est encadrée quand cette section est ouverte
                    if (LauncherIvar("Button1")) ApplyMenuImage(cc, gPacksSelected && cc == gPacksButton);
                    else ((NSImageView *)cc).image = ((NSImageView *)ll).image;
                    if ([cc respondsToSelector:NSSelectorFromString(@"setButtonText:")])
                        ((void (*)(id, SEL, id))objc_msgSend)(cc, NSSelectorFromString(@"setButtonText:"), title);
                    ((NSControl *)cc).target = target; ((NSControl *)cc).action = action;
                    if ([cc respondsToSelector:NSSelectorFromString(@"redraw")])
                        ((void (*)(id, SEL))objc_msgSend)(cc, NSSelectorFromString(@"redraw"));
                    [cc setNeedsDisplay:YES];
                });
        }
    }
    // Le texte « Version » se trouve juste sous le menu : on le descend au-dessus de la barre d'icônes.
    for (NSView *v in cv.subviews.firstObject.subviews) {
        if (![v isKindOfClass:NSTextField.class] || ![((NSTextField *)v).stringValue containsString:@"1."]) continue;
        NSRect vf = v.frame;
        if (NSMaxY(vf) > lowest - 2 && NSMinX(vf) < 220) { vf.origin.y = 42; v.frame = vf; }
    }
    gButtonAdded = YES;
    PacksLog(@"%lu bouton(s) ajouté(s) sous « Contenu installé »", (unsigned long)entries.count);
}

__attribute__((constructor))
static void TS3PacksInit(void) {
    // Sélection des packs : seulement si l'option « Activer la sélection des SP et EP » du Fixer est cochée.
    NSString *flag = [NSHomeDirectory() stringByAppendingPathComponent:
                      @"Library/Application Support/TS3MacFixes/packselect.on"];
    gPackSelect = [NSFileManager.defaultManager fileExistsAtPath:flag];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *n) {
        if (gPackSelect) AddMenuItem();
        for (NSWindow *w in NSApp.windows) AddButtonToWindow(w);
        // la colonne de boutons peut être construite après le lancement : on réessaie 20 s
        for (int k = 1; k <= 20; k++)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, k * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                for (NSWindow *w in NSApp.windows) AddButtonToWindow(w);
                if (k == 20 && !gButtonAdded) PacksLog(@"« Contenu installé » introuvable : boutons non ajoutés");
            });
    }];
    [nc addObserverForName:NSWindowDidBecomeKeyNotification object:nil queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *n) { if (gPackSelect) AddMenuItem(); AddButtonToWindow(n.object); }];
}
