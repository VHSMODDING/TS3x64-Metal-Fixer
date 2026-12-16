// TS3 Mac Fixes : applique les correctifs communautaires à une install légale des Sims 3 (macOS).
// Ne redistribue aucun code d'EA : il modifie l'app du joueur (dylib ajoutée, re-signature ad-hoc,
// packages copiés) et sait tout annuler. Réversible via les sauvegardes.
import SwiftUI
import AppKit

// MARK: - Localisation (français si le Mac est en français, sinon anglais)

let appIsEnglish: Bool = !(Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("fr")
func tr(_ fr: String, _ en: String) -> String { appIsEnglish ? en : fr }
// Vrai sur un Mac Apple Silicon, même si l'app tourne sous Rosetta.
let isAppleSilicon: Bool = {
    var v: Int32 = 0; var n = MemoryLayout<Int32>.size
    return sysctlbyname("hw.optional.arm64", &v, &n, nil, 0) == 0 && v == 1
}()
// Correctifs qui demandent un GPU Apple (framebuffer fetch).
let appleSiliconOnly: Set<String> = ["colors"]
func fixAvailable(_ id: String) -> Bool { isAppleSilicon || !appleSiliconOnly.contains(id) }
// Liens Markdown [texte](url) cliquables sur macOS 12+ ; sur Big Sur (macOS 11), SwiftUI ne lit pas
// le Markdown d'une String : on retire la syntaxe et le texte reste lisible.
func md(_ s: String) -> Text {
    if #available(macOS 12, *) {
        return Text((try? AttributedString(markdown: s)) ?? AttributedString(s))
    }
    var t = s.replacingOccurrences(of: "**", with: "")
    t = t.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
    return Text(t)
}

// Styles SwiftUI apparus avec macOS 12 : repli simple sur Big Sur.
extension View {
    @ViewBuilder func prominentButton(tint: Color? = nil) -> some View {
        if #available(macOS 12, *) {
            if let tint = tint { self.buttonStyle(.borderedProminent).tint(tint) } else { self.buttonStyle(.borderedProminent) }
        } else {
            self
        }
    }
    @ViewBuilder func selectableText() -> some View {
        if #available(macOS 12, *) { self.textSelection(.enabled) } else { self }
    }
}

// MARK: - Modèle

// Comment le correctif est posé (logique d'application).
enum FixKind { case native, package, override_, generated, shader, config, launcher }

// Ce que le correctif fait : c'est le rangement affiché dans l'interface.
enum Category: Int, CaseIterable {
    case screen, visualBugs, lighting, performance, gameplay, launcher
    var title: String {
        switch self {
        case .screen: return tr("Écran", "Screen")
        case .visualBugs: return tr("Bugs graphiques", "Visual bugs")
        case .lighting: return tr("Lumière et couleurs", "Light and colours")
        case .performance: return tr("Performances", "Performance")
        case .gameplay: return tr("Jeu et interface", "Gameplay and UI")
        case .launcher: return tr("Lanceur", "Launcher")
        }
    }
    var subtitle: String {
        switch self {
        case .screen: return tr("Résolution, plein écran et netteté de l'image.", "Resolution, fullscreen and image sharpness.")
        case .visualBugs: return tr("Éléments qui s'affichent mal ou pas du tout sur Mac.", "Things that look wrong or don't show up at all on Mac.")
        case .lighting: return tr("Teinte, luminosité et halo de l'image.", "Tint, brightness and glow of the image.")
        case .performance: return tr("Réglages et mod pour un jeu plus fluide.", "Settings and a mod for smoother gameplay.")
        case .gameplay: return tr("Clics, police et mods de jeu.", "Clicking, font and gameplay mods.")
        case .launcher: return tr("Le lanceur des Sims 3 (Sims3Launcher.app).", "The Sims 3 Launcher (Sims3Launcher.app).")
        }
    }
    var icon: String {
        switch self {
        case .screen: return "display"
        case .visualBugs: return "ant"
        case .lighting: return "sun.max"
        case .performance: return "speedometer"
        case .gameplay: return "cursorarrow.click"
        case .launcher: return "play.rectangle"
        }
    }
}

// Méthode affichée en petit à côté du nom : comment le correctif agit sur le jeu.
func methodLabel(_ k: FixKind) -> String {
    switch k {
    case .native: return tr("bibliothèque native", "native library")
    case .package, .override_: return tr("mod", "mod")
    case .generated: return tr("mod créé depuis ton jeu", "mod built from your game")
    case .shader: return tr("shader", "shader")
    case .config: return tr("réglage du jeu", "game setting")
    case .launcher: return tr("lanceur", "launcher")
    }
}

struct Fix: Identifiable {
    let id: String
    let name: String
    let detail: String
    let kind: FixKind
    let category: Category
    var beta: Bool = false
}

let FIXES: [Fix] = [
    // Écran
    Fix(id: "resolution", name: tr("Résolutions natives macOS","Native macOS resolutions"), detail: tr("Ajoute 1512×982, 1728×1117 et les tailles Apple Silicon.","Adds 1512×982, 1728×1117 and Apple Silicon sizes."), kind: .native, category: .screen),
    Fix(id: "fullscreen", name: tr("Plein écran","Fullscreen"), detail: tr("La fenêtre du jeu couvre tout l'écran.","The game window covers the whole display."), kind: .native, category: .screen),
    Fix(id: "aniso", name: tr("Filtrage anisotrope","Anisotropic filtering"), detail: tr("Sols, routes et murs plus nets en biais. L'interface et les ombres ne sont pas touchées.","Sharper floors, roads and walls at angles. The interface and shadows are left untouched."), kind: .native, category: .screen, beta: true),
    Fix(id: "pacing", name: tr("Images régulières (écrans 120 Hz)","Steady frame pacing (120 Hz displays)"), detail: tr("Sur les écrans ProMotion et à plus de 75 Hz, le jeu affiche ses images à un rythme régulier (60 i/s sur un écran 120 Hz) au lieu de saccader. Aucun effet sur un écran 60 Hz.","On ProMotion and other displays above 75 Hz, the game shows its frames at a steady pace (60 fps on a 120 Hz display) instead of stuttering. No effect on 60 Hz displays."), kind: .native, category: .screen, beta: true),
    // Bugs graphiques
    Fix(id: "oceanwaves", name: tr("Vagues de l'océan invisibles","Invisible ocean waves"), detail: tr("Les vagues posées le long des plages s'affichent à nouveau (corrige aussi les sillages des bateaux, qui utilisent le même rendu). Fabriqué à partir des fichiers de ton jeu.","Waves placed along beaches show up again (boat wakes, which use the same rendering, are fixed too). Built from your own game files."), kind: .generated, category: .visualBugs),
    Fix(id: "posters", name: tr("Affiches et pubs des bâtiments","Posters and ads on buildings"), detail: tr("Les affiches de films du cinéma, les grands panneaux publicitaires et les enseignes des bâtiments communautaires s'affichent à nouveau au lieu d'un carré gris. Fabriqué à partir des fichiers de ton jeu.","Movie posters on the theatre, large billboards and signs on community buildings show up again instead of a grey square. Built from your own game files."), kind: .generated, category: .visualBugs),
    Fix(id: "redflashlots", name: tr("Flash rouge sur les gros lots","Red flashing lots fix"), detail: tr("Plus de grands triangles rouges sur l'écran quand on dézoome sur un lot chargé en objets.","No more large red triangles across the screen when zooming out on lots with many objects."), kind: .native, category: .visualBugs),
    Fix(id: "terrainpaint", name: tr("Peinture du terrain qui disparaît","Disappearing terrain paint"), detail: tr("La peinture du lot reste affichée après chaque coup de pinceau.","Lot paint stays visible after each brush stroke."), kind: .native, category: .visualBugs),
    Fix(id: "snowwalls", name: tr("Murs troués par les routes enneigées","Walls holed by snowy roads"), detail: tr("En hiver, les murs ne laissent plus voir la route derrière eux.","In winter, walls no longer show the road behind them."), kind: .native, category: .visualBugs),
    Fix(id: "redpool", name: tr("Piscines rouges","Red pools"), detail: tr("L'eau des piscines n'est plus rouge ou rose.","Pool water is no longer red or pink."), kind: .shader, category: .visualBugs),
    Fix(id: "frostwindows", name: tr("Vitres givrées qui clignotent","Flickering frosted windows"), detail: tr("En hiver, les fenêtres des bâtiments communautaires ne clignotent plus.","In winter, community building windows no longer flicker."), kind: .shader, category: .visualBugs),
    Fix(id: "eyelashes", name: tr("Cils EA buggés","Buggy EA eyelashes"), detail: tr("Retire les cils EA qui bugguent ([Slamyy](https://modthesims.info/m/10188588)).","Removes buggy EA eyelashes ([Slamyy](https://modthesims.info/m/10188588))."), kind: .override_, category: .visualBugs),
    // Lumière et couleurs
    Fix(id: "sunreflect", name: tr("Éclairage et reflets bleutés","Bluish lighting and reflections"), detail: tr("Lumière et reflets de couleur naturelle au lieu de la teinte bleue, à l'intérieur comme à l'extérieur. Nécessite que les correctifs « Vitres givrées qui clignotent » et « Piscines rouges » (Bugs graphiques) soient aussi actifs.","Natural-coloured light and reflections instead of the blue tint, indoors and outdoors. Requires the \u{201C}Flickering frosted windows\u{201D} and \u{201C}Red pools\u{201D} fixes (Visual bugs) to be active too."), kind: .shader, category: .lighting),
    Fix(id: "windowlight", name: tr("Intérieurs moins sombres", "Brighter interiors"), detail: tr("Renforce la lumière entrant par les fenêtres, y compris les fenêtres téléchargées utilisant une source lumineuse compatible. Intensité adaptée à la taille.", "Increases window light, including downloaded windows using a compatible light source. Adjusted to window size."), kind: .native, category: .lighting),
    Fix(id: "nobloom", name: tr("Supprimer l'effet bloom (halo lumineux)","Remove bloom (glow) effect"), detail: tr("Image moins voilée. Retire aussi le halo des lampes et des phares, et la brume de chaleur en Égypte.","Less washed-out image. Also removes the glow of lamps and headlights, and the heat haze in Egypt."), kind: .config, category: .lighting),
    Fix(id: "colors", name: tr("Couleurs en jeu", "In-game colours"), detail: tr("Change le rendu de l'image pendant la partie : HD, éclatant, cartoon, noir et blanc, sépia ou doux et lumineux. Le style se change en jeu au clavier.", "Changes the look of the picture while you play: HD, vivid, cartoon, black and white, sepia or soft glow. Switch styles in game with the keyboard."), kind: .native, category: .lighting, beta: true),
    // Performances
    Fix(id: "gfxrules", name: tr("Paramètres graphiques conseillés pour Apple Silicon","Recommended graphics settings for Apple Silicon"), detail: tr("Ombres plus fines, Sims et objets plus détaillés, mémoire de ressources ~4 Go. Mets la qualité des Sims sur Très élevée dans les options du jeu.","Finer shadows, more detailed Sims and objects, ~4 GB resource memory. Set Sim quality to Very High in the game options."), kind: .config, category: .performance),
    Fix(id: "perfini", name: tr("Réglages de performance conseillés pour Apple Silicon","Recommended performance settings for Apple Silicon"), detail: tr("Plus de temps de calcul pour les Sims, les chargements et les textures, mémoire de ressources ~4 Go.","More processing time for Sims, loading and textures; ~4 GB resource memory."), kind: .config, category: .performance),
    Fix(id: "smoothpatch", name: "Smooth Patch", detail: tr("Jeu plus fluide ([LazyDuchess](https://modthesims.info/m/10124945)).","Smoother gameplay ([LazyDuchess](https://modthesims.info/m/10124945))."), kind: .package, category: .performance),
    // Jeu et interface
    Fix(id: "oceaninsect", name: tr("Clic océan + insectes","Ocean + insects clicking"), detail: tr("Rend l'océan, les insectes et les collectibles cliquables. Remplace UI.dll : si tu utilises Tiny UI Fix, régénère-le après.","Makes the ocean, insects and collectibles clickable. Replaces UI.dll: if you use Tiny UI Fix, regenerate it afterwards."), kind: .override_, category: .gameplay),
    Fix(id: "sfprofont", name: tr("Police SF Font Bold","SF Font Bold"), detail: tr("Police de l'interface au style macOS.","macOS-style interface font."), kind: .override_, category: .gameplay),
    // Lanceur
    Fix(id: "launcherfix", name: tr("Réparation du lanceur","Launcher repair"), detail: tr("Plus de plantage dans Téléchargements, Envois, Contenu installé ou en quittant ; installation des Sims3Pack et boutons « Afficher le fichier » réparés.","No more crashes in Downloads, Uploads, Installed Content or on quit; Sims3Pack install and Show file buttons work again."), kind: .launcher, category: .launcher),
    Fix(id: "packselect", name: tr("Activer la sélection des SP et EP","Enable EP and SP selection"), detail: tr("Ajoute un bouton « Extensions » au lanceur pour choisir les packs à charger. Installe aussi « Réparation du lanceur ».","Adds a \u{201C}Packs\u{201D} button to the launcher to choose which packs load. Also installs \u{201C}Launcher repair\u{201D}."), kind: .launcher, category: .launcher),
]

// MARK: - Moteur

final class Engine: ObservableObject {
    @Published var gamePath: String = ""      // chemin du Sims3Launcher.app (ou The Sims 3.app)
    @Published var log: String = ""
    @Published var enabled: [String: Bool] = ["resolution": true, "oceaninsect": true, "redpool": true, "snowwalls": true, "frostwindows": true, "sunreflect": true, "terrainpaint": true, "redflashlots": true, "oceanwaves": true, "posters": true, "launcherfix": true]
    @Published var busy = false
    @Published var result: Bool? = nil   // fin de la dernière opération : true = OK, false = échec
    @Published var showThanks = false    // pop-up de remerciement après « Appliquer » réussi

    var bundleRes: String { Bundle.main.resourcePath ?? "" }
    func bundledLibrary(_ name: String) -> String {
        if let frameworks = Bundle.main.privateFrameworksPath {
            let path = (frameworks as NSString).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        return (bundleRes as NSString).appendingPathComponent(name)
    }
    var supportDir: String {
        let d = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/TS3MacFixes")
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }

    func L(_ s: String) { DispatchQueue.main.async { self.log += s + "\n" } }

    // Trouve l'app interne "The Sims 3.app/Contents" à partir du chemin choisi.
    func innerContents(_ picked: String) -> String? {
        let fm = FileManager.default
        // cas 1 : on a pointé le Sims3Launcher.app
        let c1 = (picked as NSString).appendingPathComponent("Contents/Resources/The Sims 3.app/Contents")
        if fm.fileExists(atPath: (c1 as NSString).appendingPathComponent("MacOS/The Sims 3")) { return c1 }
        // cas 2 : on a pointé directement The Sims 3.app
        let c2 = (picked as NSString).appendingPathComponent("Contents")
        if fm.fileExists(atPath: (c2 as NSString).appendingPathComponent("MacOS/The Sims 3")) { return c2 }
        return nil
    }

    // Coche les toggles selon ce qui est DÉJÀ installé, pour refléter l'état réel.
    func detectState() {
        guard let c = innerContents(gamePath) else { return }
        let fm = FileManager.default
        let macos = (c as NSString).appendingPathComponent("MacOS")
        let hasDylib = fm.fileExists(atPath: (macos as NSString).appendingPathComponent("libts3fix.dylib"))
        var full = false, res = false
        var aniso = false, pacing = false, snow = false, paint = false, windowLight = false, redFlash = false, colors = false
        if hasDylib, let conf = try? String(contentsOfFile: (supportDir as NSString).appendingPathComponent("ts3fixes.conf"), encoding: .utf8) {
            full = conf.contains("fullscreen=1"); res = conf.contains("resolution=1")
            aniso = conf.contains("aniso=1")
            // l'ancien « Triple buffering » (supprimé) est remplacé par « Images régulières »
            pacing = conf.contains("pacing=1") || (!conf.contains("pacing=") && conf.contains("buffering=1"))
            windowLight = conf.contains("windowlight=1"); snow = conf.contains("snowfix=1"); paint = conf.contains("paintfix=1"); redFlash = conf.contains("redfix=1")
            colors = conf.contains("toon=1")
        } else if hasDylib { full = true; res = true; aniso = true }
        let (f,r,a,bf,sw,tp,wl) = (full,res,aniso,pacing,snow,paint,windowLight)
        DispatchQueue.main.async { self.enabled["fullscreen"] = f; self.enabled["resolution"] = r; self.enabled["aniso"] = a; self.enabled["pacing"] = bf; self.enabled["snowwalls"] = sw; self.enabled["terrainpaint"] = tp; self.enabled["windowlight"] = wl }
        let rfl = redFlash, col = colors; DispatchQueue.main.async { self.enabled["redflashlots"] = rfl; self.enabled["colors"] = col }
        if let mods = userMods() {
            for (id, file) in packageFiles {
                let on = fm.fileExists(atPath: (mods as NSString).appendingPathComponent(file))
                DispatchQueue.main.async { self.enabled[id] = on }
            }
        }
        if let overrides = userOverrides() {
            for (id, file) in overrideFiles {
                let legacy = id == "oceaninsect" && userMods().map { fm.fileExists(atPath: ($0 as NSString).appendingPathComponent(file)) } == true
                let on = legacy || fm.fileExists(atPath: (overrides as NSString).appendingPathComponent(file))
                DispatchQueue.main.async { self.enabled[id] = on }
            }
        }
        if let overrides = userOverrides() {
            let on = fm.fileExists(atPath: (overrides as NSString).appendingPathComponent(wavesFile))
            DispatchQueue.main.async { self.enabled["oceanwaves"] = on }
            let posters = fm.fileExists(atPath: (overrides as NSString).appendingPathComponent(postersFile))
            DispatchQueue.main.async { self.enabled["posters"] = posters }
        }
        if var data = fm.contents(atPath: shaderPath(c)) {
            // L'éclairage (nouvelle ou ancienne version) recouvre des octets des autres correctifs :
            // on le retire en mémoire avant de tester ceux-ci.
            var sunOn = false
            for sid in ["sunreflect", "sunreflect_old"] {
                guard let r = shaderRanges(sid), checkShader(data, r, install: false) == .needsApply else { continue }
                sunOn = true
                for (off, f, _) in r { data.replaceSubrange(off..<off+f.count, with: f) }
            }
            for id in ["redpool","frostwindows"] {
                var on = false
                if let r = shaderRanges(id) { on = (checkShader(data, r, install: true) == .already) }
                let v = on; DispatchQueue.main.async { self.enabled[id] = v }
            }
            let sv = sunOn; DispatchQueue.main.async { self.enabled["sunreflect"] = sv }
        }
        for cfg in configPatches {
            if let cp = configPatch(cfg.json),
               let txt = try? String(contentsOfFile: (c as NSString).appendingPathComponent(cp.file), encoding: .utf8) {
                let on = gfxState(txt, cp.pairs, install: true) == .already, id = cfg.id
                DispatchQueue.main.async { self.enabled[id] = on }
            }
        }
        let lf = launcherFixInstalled()
        let ps = FileManager.default.fileExists(atPath: packSelectFlag)
        DispatchQueue.main.async { self.enabled["launcherfix"] = lf; self.enabled["packselect"] = ps }
        // état du dossier Mods
        if let root = userDataRoot() {
            let mods = (root as NSString).appendingPathComponent("Mods")
            let pk = fm.fileExists(atPath: (mods as NSString).appendingPathComponent("Packages"))
            let ov = fm.fileExists(atPath: (mods as NSString).appendingPathComponent("Overrides"))
            let cf = fm.fileExists(atPath: (mods as NSString).appendingPathComponent("Resource.cfg"))
            L(tr("Dossier Mods :", "Mods folder:") + " Packages \(pk ? "✓" : "✗"), Overrides \(ov ? "✓" : "✗"), Resource.cfg \(cf ? "✓" : "✗")" + ((pk && ov && cf) ? "" : tr(" : sera créé à l'application.", ": missing items will be created when applying.")))
        } else {
            L(tr("Dossier de jeu utilisateur non trouvé (lance le jeu une fois pour le créer).", "Game user folder not found (launch the game once to create it)."))
        }
    }

    func autodetect() {
        guard !busy else { return }
        busy = true
        L(tr("Recherche du jeu…", "Searching for the game…"))
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var candidates: [String] = []
            // Spotlight finds registered applications even outside the usual folders.
            let (_, output) = self.run("/usr/bin/mdfind", ["kMDItemFSName == 'Sims3Launcher.app'c || kMDItemFSName == 'The Sims 3.app'c || kMDItemFSName == 'The Sims 3 Launcher.app'c"])
            candidates += output.components(separatedBy: .newlines).filter { !$0.isEmpty }
            // Also search application folders when Spotlight is disabled or incomplete.
            for root in ["/Applications", (NSHomeDirectory() as NSString).appendingPathComponent("Applications")] {
                guard let enumerator = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isPackageKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" {
                    candidates.append(url.path)
                }
            }
            let found = candidates.sorted().first { self.innerContents($0) != nil }
            DispatchQueue.main.async {
                self.busy = false
                if let path = found {
                    self.gamePath = path
                    self.L(tr("Jeu détecté : \(path)", "Game detected: \(path)"))
                    self.detectState()
                } else {
                    self.L(tr("Jeu non détecté automatiquement : utilise « Parcourir ».", "Game not detected automatically. Use Browse to select it."))
                }
            }
        }
    }

    // Racine utilisateur "Electronic Arts/<Les Sims 3|The Sims 3|...>".
    func userDataRoot() -> String? {
        let base = (NSHomeDirectory() as NSString).appendingPathComponent("Documents/Electronic Arts")
        let fm = FileManager.default
        // noms connus d'abord
        for name in ["Les Sims 3", "The Sims 3", "Die Sims 3", "Los Sims 3", "The Sims 3 "] {
            let p = (base as NSString).appendingPathComponent(name)
            if fm.fileExists(atPath: p) { return p }
        }
        // sinon, tout dossier contenant "Sims 3"
        if let items = try? fm.contentsOfDirectory(atPath: base) {
            for it in items where it.contains("Sims 3") {
                let p = (base as NSString).appendingPathComponent(it)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { return p }
            }
        }
        return nil
    }

    func userMods() -> String? {
        guard let root = userDataRoot() else { return nil }
        return (root as NSString).appendingPathComponent("Mods/Packages")
    }

    static let resourcesCfg = """
    Priority 500
    PackedFile Packages/*.package
    PackedFile Packages/*/*.package
    PackedFile Packages/*/*/*.package
    PackedFile Packages/*/*/*/*.package
    PackedFile Packages/*/*/*/*/*.package

    Priority 1000
    PackedFile Overrides/*.package
    PackedFile Overrides/*/*.package
    PackedFile Overrides/*/*/*.package

    """

    // Crée Mods/Packages, Mods/Overrides et Resource.cfg si besoin. Renvoie false si pas de dossier jeu.
    @discardableResult
    func ensureModsSetup() -> Bool {
        guard let root = userDataRoot() else {
            L(tr("⚠️ Dossier du jeu introuvable dans Documents/Electronic Arts : lance le jeu une fois, puis réessaie.", "⚠️ Game folder not found in Documents/Electronic Arts. Launch the game once, then try again."))
            return false
        }
        let fm = FileManager.default
        let mods = (root as NSString).appendingPathComponent("Mods")
        let pkgs = (mods as NSString).appendingPathComponent("Packages")
        let over = (mods as NSString).appendingPathComponent("Overrides")
        do {
            for d in [mods, pkgs, over] where !fm.fileExists(atPath: d) {
                try fm.createDirectory(atPath: d, withIntermediateDirectories: true)
                L(tr("Créé : \(d)", "Created: \(d)"))
            }
            let cfg = (mods as NSString).appendingPathComponent("Resource.cfg")
            if !fm.fileExists(atPath: cfg) {
                try Engine.resourcesCfg.write(toFile: cfg, atomically: true, encoding: .utf8)
                L(tr("Resource.cfg créé.", "Resource.cfg created."))
            } else {
                let existing = try String(contentsOfFile: cfg, encoding: .utf8)
                let lines = existing.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                func hasRule(_ path: String) -> Bool {
                    lines.contains { line in
                        let parts = line.split(whereSeparator: { $0.isWhitespace })
                        return parts.count >= 2 && parts[0] == "packedfile" && parts[1] == Substring(path)
                    }
                }
                var additions = ""
                if !hasRule("packages/*.package") { additions += "\nPriority 500\nPackedFile Packages/*.package\n" }
                if !hasRule("overrides/*.package") { additions += "\nPriority 1000\nPackedFile Overrides/*.package\n" }
                if additions.isEmpty {
                    L(tr("Resource.cfg déjà configuré.", "Resource.cfg is already configured."))
                } else {
                    let backup = cfg + ".bak_ts3macfixes"
                    if !fm.fileExists(atPath: backup) { try fm.copyItem(atPath: cfg, toPath: backup) }
                    try (existing + "\n" + additions).write(toFile: cfg, atomically: true, encoding: .utf8)
                    L(tr("Resource.cfg mis à jour (sauvegarde conservée).", "Resource.cfg updated (backup preserved)."))
                }
            }
        } catch {
            L(tr("Impossible de configurer Mods : \(error)", "Could not configure Mods: \(error)"))
            return false
        }
        return true
    }

    func run(_ exe: String, _ args: [String]) -> (Int32, String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return (-1, tr("lancement impossible: \(error)", "Could not launch: \(error)")) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    // MARK: Mach-O : insérer LC_LOAD_DYLIB @loader_path/libts3fix.dylib si absent
    func ensureLoadCommand(_ binaryPath: String, _ dylibName: String = "libts3fix.dylib") -> Bool {
        guard var d = FileManager.default.contents(atPath: binaryPath) else { L(tr("binaire introuvable", "Binary not found")); return false }
        let name = "@loader_path/" + dylibName
        if d.withUnsafeBytes({ raw -> Bool in
            let p = raw.bindMemory(to: UInt8.self)
            let nameBytes = Array(name.utf8)
            // recherche grossière de la chaîne déjà présente
            if let _ = (0..<(p.count - nameBytes.count)).first(where: { i in
                var ok = true; for j in 0..<nameBytes.count where p[i+j] != nameBytes[j] { ok = false; break }; return ok
            }) { return true }
            return false
        }) { L(tr("load command déjà présent.", "Load command already present.")); return true }

        func u32(_ off: Int) -> UInt32 { d.subdata(in: off..<off+4).withUnsafeBytes { $0.load(as: UInt32.self) } }
        func setU32(_ off: Int, _ v: UInt32) { var vv = v; let b = Data(bytes: &vv, count: 4); d.replaceSubrange(off..<off+4, with: b) }
        let magic = u32(0)
        guard magic == 0xfeedfacf else { L(tr("pas un Mach-O 64 (0x\(String(magic,radix:16)))", "Not a 64-bit Mach-O (0x\(String(magic,radix:16)))")); return false }
        let ncmds = u32(16); let sizeofcmds = u32(20)
        let endLC = 32 + Int(sizeofcmds)
        // taille commande : 24 + nom (terminé par 0, aligné 8)
        var nameData = Array(name.utf8); nameData.append(0)
        var cmdsize = 24 + nameData.count
        cmdsize = (cmdsize + 7) / 8 * 8
        if endLC + cmdsize > 0x2000 { L(tr("pas de place dans l'en-tête Mach-O.", "No space in the Mach-O header.")); return false }
        var cmd = Data()
        func app32(_ v: UInt32) { var vv = v; cmd.append(Data(bytes: &vv, count: 4)) }
        app32(0xC)                 // LC_LOAD_DYLIB
        app32(UInt32(cmdsize))
        app32(24)                  // name offset
        app32(2)                   // timestamp
        app32(0x10000)             // current version
        app32(0x10000)             // compat version
        cmd.append(contentsOf: nameData)
        while cmd.count < cmdsize { cmd.append(0) }
        d.replaceSubrange(endLC..<endLC+cmdsize, with: cmd)
        setU32(16, ncmds + 1)
        setU32(20, sizeofcmds + UInt32(cmdsize))
        do { try d.write(to: URL(fileURLWithPath: binaryPath)) } catch { L(tr("écriture binaire: \(error)", "Writing binary: \(error)")); return false }
        L(tr("load command inséré.", "Load command inserted."))
        return true
    }

    func backupOnce(_ contents: String) {
        let fm = FileManager.default
        let bdir = (supportDir as NSString).appendingPathComponent("backup")
        try? fm.createDirectory(atPath: bdir, withIntermediateDirectories: true)
        let binBK = (bdir as NSString).appendingPathComponent("The Sims 3.bin.original")
        if !fm.fileExists(atPath: binBK) {
            try? fm.copyItem(atPath: (contents as NSString).appendingPathComponent("MacOS/The Sims 3"), toPath: binBK)
            let csBK = (bdir as NSString).appendingPathComponent("_CodeSignature.original")
            try? fm.copyItem(atPath: (contents as NSString).appendingPathComponent("_CodeSignature"), toPath: csBK)
            L(tr("Sauvegarde d'origine créée.", "Original backup created."))
        }
    }

    let nativeIds = ["resolution","fullscreen","aniso","pacing","snowwalls","terrainpaint","windowlight","redflashlots","colors"]
    func applyNative(_ contents: String) -> Bool {
        let fm = FileManager.default
        let macos = (contents as NSString).appendingPathComponent("MacOS")
        let dylibSrc = bundledLibrary("libts3fix.dylib")
        let dylibDst = (macos as NSString).appendingPathComponent("libts3fix.dylib")
        let bin = (macos as NSString).appendingPathComponent("The Sims 3")
        let ent = (bundleRes as NSString).appendingPathComponent("entitlements.plist")
        guard fm.fileExists(atPath: dylibSrc) else { L(tr("dylib absente du bundle.", "Dylib missing from the app bundle.")); return false }
        backupOnce(contents)
        // config dans le dossier utilisateur (PAS dans MacOS/, sinon codesign refuse le bundle)
        func b(_ id: String) -> Int { (enabled[id] ?? false) ? 1 : 0 }
        let conf = "fullscreen=\(b("fullscreen"))\nresolution=\(b("resolution"))\naniso=\(b("aniso"))\npacing=\(b("pacing"))\nsnowfix=\(b("snowwalls"))\npaintfix=\(b("terrainpaint"))\nwindowlight=\(b("windowlight"))\nredfix=\(b("redflashlots"))\ntoon=\(fixAvailable("colors") ? b("colors") : 0)\nss=0\n"
        try? conf.write(toFile: (supportDir as NSString).appendingPathComponent("ts3fixes.conf"), atomically: true, encoding: .utf8)
        // nettoyer un éventuel ancien conf mal placé
        try? FileManager.default.removeItem(atPath: (macos as NSString).appendingPathComponent("ts3fixes.conf"))
        // dylib
        try? fm.removeItem(atPath: dylibDst)
        do { try fm.copyItem(atPath: dylibSrc, toPath: dylibDst) } catch { L(tr("copie dylib: \(error)", "Copying dylib: \(error)")); return false }
        _ = run("/usr/bin/codesign", ["-f","-s","-", dylibDst])
        // load command
        if !ensureLoadCommand(bin) { return false }
        // re-signature de l'app interne (le bundle .app, PAS le dossier Contents)
        let appBundle = (contents as NSString).deletingLastPathComponent
        let (rc, out) = run("/usr/bin/codesign", ["-f","-s","-","--entitlements", ent, appBundle])
        if rc != 0 { L(tr("codesign a échoué:\n\(out)", "Code signing failed:\n\(out)")); return false }
        L(tr("Correctifs natifs appliqués.","Native fixes applied."))
        return true
    }

    func revertNative(_ contents: String) {
        let fm = FileManager.default
        let macos = (contents as NSString).appendingPathComponent("MacOS")
        let bdir = (supportDir as NSString).appendingPathComponent("backup")
        let binBK = (bdir as NSString).appendingPathComponent("The Sims 3.bin.original")
        let bin = (macos as NSString).appendingPathComponent("The Sims 3")
        if fm.fileExists(atPath: binBK) {
            try? fm.removeItem(atPath: bin); try? fm.copyItem(atPath: binBK, toPath: bin)
            let csBK = (bdir as NSString).appendingPathComponent("_CodeSignature.original")
            let cs = (contents as NSString).appendingPathComponent("_CodeSignature")
            if fm.fileExists(atPath: csBK) { try? fm.removeItem(atPath: cs); try? fm.copyItem(atPath: csBK, toPath: cs) }
            L(tr("Binaire + signature d'origine restaurés.", "Original binary and signature restored."))
        }
        try? fm.removeItem(atPath: (macos as NSString).appendingPathComponent("libts3fix.dylib"))
        try? fm.removeItem(atPath: (macos as NSString).appendingPathComponent("ts3fixes.conf"))
        try? fm.removeItem(atPath: (supportDir as NSString).appendingPathComponent("ts3fixes.conf"))
        L(tr("Correctifs natifs retirés.", "Native fixes removed."))
    }


    // MARK: Lanceur (Sims3Launcher.app) : correctifs du launcher d'EA

    // Le chemin choisi peut être Sims3Launcher.app ou le The Sims 3.app qu'il contient.
    // Sélection des packs : le module du lanceur ne s'affiche que si ce fichier témoin existe.
    var packSelectFlag: String { (supportDir as NSString).appendingPathComponent("packselect.on") }
    // Remet dans « The Sims 3 Packs » tout pack rangé dans DisabledExtensions.
    func restoreDisabledPacks() -> Bool {
        guard let app = launcherApp(gamePath) else { return true }
        let fm = FileManager.default
        let packs = ((app as NSString).deletingLastPathComponent as NSString).appendingPathComponent("The Sims 3 Packs")
        let off = (packs as NSString).appendingPathComponent("DisabledExtensions")
        guard let items = try? fm.contentsOfDirectory(atPath: off) else { return true }
        var ok = true
        for name in items where name.count == 4 && (name.hasPrefix("EP") || name.hasPrefix("SP")) {
            let dst = (packs as NSString).appendingPathComponent(name)
            if fm.fileExists(atPath: dst) { L(tr("\(name) existe en double, laissé dans DisabledExtensions.", "\(name) exists twice; left in DisabledExtensions.")); ok = false; continue }
            do { try fm.moveItem(atPath: (off as NSString).appendingPathComponent(name), toPath: dst); L(tr("Pack \(name) réactivé.", "Pack \(name) enabled again.")) }
            catch { L(tr("Réactivation \(name) : \(error.localizedDescription)", "Enabling \(name): \(error.localizedDescription)")); ok = false }
        }
        if (try? fm.contentsOfDirectory(atPath: off))?.isEmpty == true { try? fm.removeItem(atPath: off) }
        return ok
    }
    func applyPackSelect(install: Bool) -> Bool {
        let fm = FileManager.default
        if install {
            if fm.createFile(atPath: packSelectFlag, contents: Data()) { L(tr("Sélection des SP et EP activée dans le lanceur.", "EP and SP selection enabled in the launcher.")); return true }
            L(tr("Impossible d'activer la sélection des packs.", "Could not enable pack selection.")); return false
        }
        if fm.fileExists(atPath: packSelectFlag) { try? fm.removeItem(atPath: packSelectFlag); L(tr("Sélection des SP et EP désactivée.", "EP and SP selection disabled.")) }
        return restoreDisabledPacks()
    }
    func launcherApp(_ picked: String) -> String? {
        let fm = FileManager.default
        func isLauncher(_ app: String) -> Bool {
            guard let d = NSDictionary(contentsOfFile: (app as NSString).appendingPathComponent("Contents/Info.plist")),
                  let ident = d["CFBundleIdentifier"] as? String, ident.contains("thesims3.launcher"),
                  let exe = d["CFBundleExecutable"] as? String else { return false }
            return fm.fileExists(atPath: (app as NSString).appendingPathComponent("Contents/MacOS/" + exe))
        }
        if isLauncher(picked) { return picked }
        // .../Sims3Launcher.app/Contents/Resources/The Sims 3.app -> remonter de trois niveaux
        var up = picked as NSString
        for _ in 0..<3 { up = up.deletingLastPathComponent as NSString }
        return isLauncher(up as String) ? (up as String) : nil
    }

    func launcherBinary(_ app: String) -> String? {
        guard let d = NSDictionary(contentsOfFile: (app as NSString).appendingPathComponent("Contents/Info.plist")),
              let exe = d["CFBundleExecutable"] as? String else { return nil }
        return (app as NSString).appendingPathComponent("Contents/MacOS/" + exe)
    }

    func launcherFixInstalled() -> Bool {
        guard let app = launcherApp(gamePath), let bin = launcherBinary(app) else { return false }
        let macos = (bin as NSString).deletingLastPathComponent
        return FileManager.default.fileExists(atPath: (macos as NSString).appendingPathComponent("libts3launcherfix.dylib"))
    }

    func applyLauncherFix(install: Bool) -> Bool {
        let fm = FileManager.default
        guard let app = launcherApp(gamePath), let bin = launcherBinary(app) else {
            if install { L(tr("Sims3Launcher.app introuvable : correctif du lanceur ignoré.",
                              "Sims3Launcher.app not found; launcher fix skipped.")) }
            return !install
        }
        let macos = (bin as NSString).deletingLastPathComponent
        let dylibDst = (macos as NSString).appendingPathComponent("libts3launcherfix.dylib")
        let bdir = (supportDir as NSString).appendingPathComponent("backup")
        try? fm.createDirectory(atPath: bdir, withIntermediateDirectories: true)
        let binBK = (bdir as NSString).appendingPathComponent("Launcher.bin.original")
        let csSrc = (app as NSString).appendingPathComponent("Contents/_CodeSignature")
        let csBK = (bdir as NSString).appendingPathComponent("Launcher_CodeSignature.original")

        if !install {
            if fm.fileExists(atPath: binBK) {
                try? fm.removeItem(atPath: bin)
                try? fm.copyItem(atPath: binBK, toPath: bin)
                if fm.fileExists(atPath: csBK) {
                    try? fm.removeItem(atPath: csSrc); try? fm.copyItem(atPath: csBK, toPath: csSrc)
                }
                L(tr("Lanceur : binaire et signature d'origine restaurés.",
                     "Launcher: original binary and signature restored."))
            }
            try? fm.removeItem(atPath: dylibDst)
            return true
        }

        let dylibSrc = bundledLibrary("libts3launcherfix.dylib")
        let ent = (bundleRes as NSString).appendingPathComponent("entitlements.plist")
        guard fm.fileExists(atPath: dylibSrc) else {
            L(tr("dylib du lanceur absente du bundle.", "Launcher dylib missing from the app bundle.")); return false
        }
        if !fm.fileExists(atPath: binBK) {
            try? fm.copyItem(atPath: bin, toPath: binBK)
            if fm.fileExists(atPath: csSrc), !fm.fileExists(atPath: csBK) {
                try? fm.copyItem(atPath: csSrc, toPath: csBK)
            }
            L(tr("Lanceur : sauvegarde d'origine créée.", "Launcher: original backup created."))
        }
        try? fm.removeItem(atPath: dylibDst)
        do { try fm.copyItem(atPath: dylibSrc, toPath: dylibDst) }
        catch { L(tr("copie dylib du lanceur : \(error)", "Copying launcher dylib: \(error)")); return false }
        _ = run("/usr/bin/codesign", ["-f","-s","-", dylibDst])
        // on repart du binaire d'origine pour ne jamais empiler deux load commands
        try? fm.removeItem(atPath: bin)
        try? fm.copyItem(atPath: binBK, toPath: bin)
        if !ensureLoadCommand(bin, "libts3launcherfix.dylib") { return false }
        let (rc, out) = run("/usr/bin/codesign", ["-f","-s","-","--entitlements", ent, app])
        if rc != 0 { L(tr("codesign du lanceur a échoué:\n\(out)", "Launcher code signing failed:\n\(out)")); return false }
        _ = run("/usr/bin/xattr", ["-dr","com.apple.quarantine", app])
        L(tr("Lanceur : correctifs appliqués.", "Launcher: fixes applied."))
        return true
    }

    let packageFiles: [String: String] = [
        "smoothpatch": "SmoothPatchMac.package",
    ]

    let overrideFiles: [String: String] = [
        "oceaninsect": "TS3Mac_OceanAndInsectPicker.package",
        "sfprofont": "SFPro_FontReplacement.package",
        "eyelashes": "SLAMYY_DR_EyelashMeshTerminator.package",
    ]

    func userOverrides() -> String? {
        guard let root = userDataRoot() else { return nil }
        return (root as NSString).appendingPathComponent("Mods/Overrides")
    }

    func applyOverride(_ id: String, install: Bool) -> Bool {
        guard let file = overrideFiles[id] else { return false }
        guard let overrides = userOverrides() else { if !install { return true }; L(tr("Dossier Mods introuvable (lance le jeu une fois ?).", "Mods folder not found (launch the game once first).")); return false }
        let fm = FileManager.default
        let dst = (overrides as NSString).appendingPathComponent(file)
        let legacy = id == "oceaninsect" ? userMods().map { ($0 as NSString).appendingPathComponent(file) } : nil
        do {
            if !install {
                for path in [dst, legacy].compactMap({ $0 }) where fm.fileExists(atPath: path) {
                    try fm.removeItem(atPath: path)
                    L(tr("Override retiré : \(path)", "Override removed: \(path)"))
                }
                return true
            }
            let src = (bundleRes as NSString).appendingPathComponent(file)
            guard fm.fileExists(atPath: src) else { L(tr("override \(file) absent du bundle.", "Override \(file) missing from the app bundle.")); return false }
            try fm.createDirectory(atPath: overrides, withIntermediateDirectories: true)
            if fm.fileExists(atPath: dst) { try fm.removeItem(atPath: dst) }
            try fm.copyItem(atPath: src, toPath: dst)
            if let old = legacy, fm.fileExists(atPath: old) { try fm.removeItem(atPath: old) }
            L(tr("Override installé : \(file)", "Override installed: \(file)"))
            return true
        } catch {
            L(tr("copie ou suppression override : \(error)", "Copying or removing override: \(error)"))
            return false
        }
    }

    // Vide les caches TS3 pour forcer le (re)chargement des mods au prochain lancement.
    func clearCaches() {
        guard let root = userDataRoot() else { return }
        let names = ["scriptCache.package","ScriptCache.package","CASPartCache.package",
                     "compositorCache.package","simCompositorCache.package","socialCache.package"]
        var n = 0
        for name in names {
            let p = (root as NSString).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: p) { try? FileManager.default.removeItem(atPath: p); n += 1 }
        }
        if n > 0 { L(tr("Caches vidés (\(n)) : les mods se chargeront au prochain lancement.", "Cleared \(n) caches; mods will load on the next launch.")) }
    }

    func applyPackage(_ id: String, install: Bool) -> Bool {
        guard let file = packageFiles[id] else { return false }
        guard let mods = userMods() else { if !install { return true }; L(tr("Dossier Mods introuvable (lance le jeu une fois ?).", "Mods folder not found (launch the game once first).")); return false }
        let dst = (mods as NSString).appendingPathComponent(file)
        if !install {
            if FileManager.default.fileExists(atPath: dst) { try? FileManager.default.removeItem(atPath: dst); L(tr("Package retiré : \(file)", "Package removed: \(file)")) }
            return true
        }
        try? FileManager.default.createDirectory(atPath: mods, withIntermediateDirectories: true)
        let src = (bundleRes as NSString).appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: src) else { L(tr("package \(file) absent du bundle.", "Package \(file) missing from the app bundle.")); return false }
        try? FileManager.default.removeItem(atPath: dst)
        do { try FileManager.default.copyItem(atPath: src, toPath: dst); L(tr("Package installé : \(file)", "Package installed: \(file)")); return true }
        catch { L(tr("copie package: \(error)", "Copying package: \(error)")); return false }
    }

    // MARK: Vagues de l'océan (mod fabriqué à partir du jeu du joueur)
    // Sur Mac, les particules « dessinées sur la surface de l'eau » (vagues oceanSurf*, sillages) ne
    // s'affichent pas. On copie la table des effets du joueur (DeltaBuild0.package) en passant ces
    // particules au rendu normal, et on la pose dans Mods/Overrides. Aucun fichier d'EA n'est fourni :
    // ocean_waves_patch.json ne contient que la position des octets à changer (1 -> 0).
    let wavesFile = "TS3Mac_OceanWaves.package"
    struct WavesPatch { let package: String; let type: UInt32; let group: UInt32; let instance: UInt64; let size: Int; let offsets: [Int] }
    func wavesPatch() -> WavesPatch? {
        let p = (bundleRes as NSString).appendingPathComponent("ocean_waves_patch.json")
        guard let d = FileManager.default.contents(atPath: p),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let pkg = o["package"] as? String, let t = o["type"] as? Int, let g = o["group"] as? Int,
              let ih = (o["instance"] as? String).flatMap({ UInt64($0, radix: 16) }),
              let size = o["size"] as? Int, let offs = o["offsets"] as? [Int] else { return nil }
        return WavesPatch(package: pkg, type: UInt32(t), group: UInt32(g), instance: ih, size: size, offsets: offs)
    }
    // Décompression RefPack (QFS) d'EA.
    func refpack(_ s: [UInt8]) -> [UInt8]? {
        guard s.count > 5 else { return nil }
        let big = s[0] & 0x80 != 0, n = big ? 4 : 3
        var p = 2, size = 0
        for i in 0..<n { size = size << 8 | Int(s[p+i]) }
        p += n; if s[0] & 0x01 != 0 { p += n }
        var out = [UInt8](); out.reserveCapacity(size)
        func lit(_ k: Int) -> Bool { guard p + k <= s.count else { return false }; out.append(contentsOf: s[p..<p+k]); p += k; return true }
        while p < s.count {
            let c = Int(s[p]); var l = 0, off = 0
            if c < 0x80 {
                guard p + 1 < s.count else { return nil }
                let b1 = Int(s[p+1]); p += 2; guard lit(c & 3) else { return nil }
                l = ((c & 0x1c) >> 2) + 3; off = ((c & 0x60) << 3) + b1 + 1
            } else if c < 0xC0 {
                guard p + 2 < s.count else { return nil }
                let b1 = Int(s[p+1]), b2 = Int(s[p+2]); p += 3; guard lit(b1 >> 6) else { return nil }
                l = (c & 0x3f) + 4; off = ((b1 & 0x3f) << 8) + b2 + 1
            } else if c < 0xE0 {
                guard p + 3 < s.count else { return nil }
                let b1 = Int(s[p+1]), b2 = Int(s[p+2]), b3 = Int(s[p+3]); p += 4; guard lit(c & 3) else { return nil }
                l = ((c & 0x0c) << 6) + b3 + 5; off = ((c & 0x10) << 12) + (b1 << 8) + b2 + 1
            } else if c < 0xFC {
                p += 1; guard lit(((c & 0x1f) << 2) + 4) else { return nil }; continue
            } else {
                p += 1; guard lit(c & 3) else { return nil }; break
            }
            guard off <= out.count else { return nil }
            for _ in 0..<l { out.append(out[out.count - off]) }
        }
        return out.count == size ? out : nil
    }
    struct ResKey: Hashable { let type: UInt32; let group: UInt32; let instance: UInt64 }
    // Lit une ressource d'un package DBPF 2.0 (index des Sims 3).
    func readDBPF(_ path: String, type: UInt32, group: UInt32, instance: UInt64) -> [UInt8]? {
        let k = ResKey(type: type, group: group, instance: instance)
        return readDBPF(path, keys: [k])[k]
    }
    // Lit plusieurs ressources d'un même package en un seul passage sur l'index.
    func readDBPF(_ path: String, keys: Set<ResKey>) -> [ResKey: [UInt8]] {
        var found = [ResKey: [UInt8]]()
        guard !keys.isEmpty, let fh = FileHandle(forReadingAtPath: path) else { return found }
        defer { try? fh.close() }
        let h = [UInt8](fh.readData(ofLength: 96))
        guard h.count == 96, h[0..<4] == [0x44,0x42,0x50,0x46][0..<4] else { return found }
        func u32(_ b: [UInt8], _ at: Int) -> UInt32 { UInt32(b[at]) | UInt32(b[at+1]) << 8 | UInt32(b[at+2]) << 16 | UInt32(b[at+3]) << 24 }
        let count = Int(u32(h, 36)), ioff = UInt64(u32(h, 64)), isize = Int(u32(h, 44))
        fh.seek(toFileOffset: ioff)
        let ix = [UInt8](fh.readData(ofLength: isize)); var q = 0
        func next() -> UInt32? { guard q + 4 <= ix.count else { return nil }; defer { q += 4 }; return u32(ix, q) }
        guard let itype = next() else { return found }
        var const_ = [UInt32?](repeating: nil, count: 4)
        for bit in 0..<4 where itype & (1 << bit) != 0 { const_[bit] = next() }
        for _ in 0..<count {
            var v = [UInt32](repeating: 0, count: 4)
            for i in 0..<4 { if let c = const_[i] { v[i] = c } else { guard let x = next() else { return found }; v[i] = x } }
            guard let off = next(), var fsize = next(), let _ = next() else { return found }
            var comp: UInt32 = 0
            if fsize & 0x80000000 != 0 { guard let cw = next() else { return found }; comp = cw & 0xFFFF }
            fsize &= 0x7fffffff
            let key = ResKey(type: v[0], group: v[1], instance: UInt64(v[2]) << 32 | UInt64(v[3]))
            guard keys.contains(key) else { continue }
            fh.seek(toFileOffset: UInt64(off))
            let raw = [UInt8](fh.readData(ofLength: Int(fsize)))
            guard raw.count == Int(fsize) else { continue }
            if comp == 0xFFFF { found[key] = refpack(raw) }
            else if comp == 0x5A42 { found[key] = (try? (Data(raw) as NSData).decompressed(using: .zlib) as Data).map { [UInt8]($0) } }
            else { found[key] = raw }
            if found.count == keys.count { break }
        }
        return found
    }
    // Écrit un package DBPF 2.0 à une ressource non compressée.
    func writeDBPF(type: UInt32, group: UInt32, instance: UInt64, data: [UInt8]) -> Data {
        writeDBPF([(ResKey(type: type, group: group, instance: instance), data)])
    }
    // Écrit un package DBPF 2.0 de plusieurs ressources non compressées.
    func writeDBPF(_ items: [(ResKey, [UInt8])]) -> Data {
        func le(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 24)] }
        var idx = le(0), body = [UInt8]()
        for (k, data) in items {
            idx += le(k.type) + le(k.group) + le(UInt32(k.instance >> 32)) + le(UInt32(k.instance & 0xffffffff))
            idx += le(UInt32(96 + body.count)) + le(UInt32(data.count) | 0x80000000) + le(UInt32(data.count)) + [0, 0, 1, 0]
            body += data
        }
        var h = [UInt8](repeating: 0, count: 96)
        func put(_ at: Int, _ v: UInt32) { h.replaceSubrange(at..<at+4, with: le(v)) }
        h.replaceSubrange(0..<4, with: [0x44,0x42,0x50,0x46]); put(4, 2); put(8, 0)
        put(36, UInt32(items.count)); put(44, UInt32(idx.count)); put(60, 3); put(64, UInt32(96 + body.count))
        return Data(h + body + idx)
    }
    func applyWaves(_ contents: String, install: Bool) -> Bool {
        guard let overrides = userOverrides() else { if !install { return true }; L(tr("Dossier Mods introuvable (lance le jeu une fois ?).", "Mods folder not found (launch the game once first).")); return false }
        let dst = (overrides as NSString).appendingPathComponent(wavesFile)
        let fm = FileManager.default
        if !install {
            if fm.fileExists(atPath: dst) { try? fm.removeItem(atPath: dst); L(tr("Vagues de l'océan : mod retiré.", "Ocean waves: mod removed.")) }
            return true
        }
        guard let wp = wavesPatch() else { L(tr("Données des vagues absentes du bundle.", "Ocean waves data missing from the app bundle.")); return false }
        let src = (contents as NSString).appendingPathComponent(wp.package)
        guard var fx = readDBPF(src, type: wp.type, group: wp.group, instance: wp.instance) else {
            L(tr("Vagues de l'océan : table des effets introuvable dans \((wp.package as NSString).lastPathComponent).", "Ocean waves: effects table not found in \((wp.package as NSString).lastPathComponent).")); return false
        }
        guard fx.count == wp.size, wp.offsets.allSatisfy({ $0 < fx.count && fx[$0] == 1 }) else {
            L(tr("Vagues de l'océan : INCOMPATIBLE avec ta version du jeu (table des effets différente) : rien installé.", "Ocean waves: incompatible with this game version (different effects table); nothing installed.")); return false
        }
        for o in wp.offsets { fx[o] = 0 }
        do {
            try fm.createDirectory(atPath: overrides, withIntermediateDirectories: true)
            try writeDBPF(type: wp.type, group: wp.group, instance: wp.instance, data: fx).write(to: URL(fileURLWithPath: dst), options: .atomic)
        } catch { L(tr("Vagues de l'océan : écriture impossible : \(error)", "Ocean waves: could not write: \(error)")); return false }
        L(tr("Vagues de l'océan : mod créé (\(wp.offsets.count) particules corrigées).", "Ocean waves: mod built (\(wp.offsets.count) particles fixed)."))
        return true
    }

    // MARK: Affiches et pubs des bâtiments (mod fabriqué à partir du jeu du joueur)
    // Les modèles des rabbit holes (cinéma, panneaux, enseignes) désignent leurs affiches comme des « pubs en jeu »
    // (type 0x8FFB80F6), jamais chargées sur Mac : le moteur met un carré gris 16×16 à la place. On copie ces modèles
    // en désignant les images comme des textures ordinaires (0x00B2D882), et on ajoute les images re-typées.
    // posters_patch.json ne contient que les clés des ressources et la position des octets à changer.
    let postersFile = "TS3Mac_Affiches.package"
    func applyPosters(_ contents: String, install: Bool) -> Bool {
        guard let overrides = userOverrides() else { if !install { return true }; L(tr("Dossier Mods introuvable (lance le jeu une fois ?).", "Mods folder not found (launch the game once first).")); return false }
        let dst = (overrides as NSString).appendingPathComponent(postersFile)
        let fm = FileManager.default
        if !install {
            if fm.fileExists(atPath: dst) { try? fm.removeItem(atPath: dst); L(tr("Affiches des bâtiments : mod retiré.", "Building posters: mod removed.")) }
            return true
        }
        let p = (bundleRes as NSString).appendingPathComponent("posters_patch.json")
        guard let d = fm.contents(atPath: p), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let from = (o["from"] as? Int).map({ UInt32($0) }), let to = (o["to"] as? Int).map({ UInt32($0) }),
              let models = o["models"] as? [[String: Any]], let images = o["images"] as? [[String: Any]] else {
            L(tr("Données des affiches absentes du bundle.", "Poster data missing from the app bundle.")); return false
        }
        struct Item { let pkg: String; let key: ResKey; let size: Int; let offsets: [Int]; let image: Bool }
        var items = [Item]()
        for m in models {
            guard let pkg = m["package"] as? String, let t = m["type"] as? Int, let g = m["group"] as? Int,
                  let i = (m["instance"] as? String).flatMap({ UInt64($0, radix: 16) }), let n = m["size"] as? Int, let offs = m["offsets"] as? [Int] else { continue }
            items.append(Item(pkg: pkg, key: ResKey(type: UInt32(t), group: UInt32(g), instance: i), size: n, offsets: offs, image: false))
        }
        for m in images {
            guard let pkg = m["package"] as? String, let g = m["group"] as? Int,
                  let i = (m["instance"] as? String).flatMap({ UInt64($0, radix: 16) }), let n = m["size"] as? Int else { continue }
            items.append(Item(pkg: pkg, key: ResKey(type: from, group: UInt32(g), instance: i), size: n, offsets: [], image: true))
        }
        func le(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 24)] }
        let fromLE = le(from), toLE = le(to)
        var out = [(ResKey, [UInt8])](), skipped = 0, imgCount = 0, modelCount = 0
        for (pkg, group) in Dictionary(grouping: items, by: { $0.pkg }).sorted(by: { $0.key < $1.key }) {
            let path = (contents as NSString).appendingPathComponent(pkg)
            let got = readDBPF(path, keys: Set(group.map { $0.key }))
            for it in group {
                guard var data = got[it.key], data.count == it.size,
                      it.offsets.allSatisfy({ $0 + 4 <= data.count && Array(data[$0..<$0+4]) == fromLE }),
                      !it.image || data.starts(with: [0x44,0x44,0x53,0x20]) else { skipped += 1; continue }
                for off in it.offsets { data.replaceSubrange(off..<off+4, with: toLE) }
                out.append((it.image ? ResKey(type: to, group: it.key.group, instance: it.key.instance) : it.key, data))
                if it.image { imgCount += 1 } else { modelCount += 1 }
            }
        }
        // Sans images ou sans modèles, le mod ne sert à rien : version du jeu différente.
        guard imgCount > 0, modelCount > 0 else {
            L(tr("Affiches des bâtiments : INCOMPATIBLE avec ta version du jeu : rien installé.", "Building posters: incompatible with this game version; nothing installed.")); return false
        }
        if skipped > 0 { L(tr("Affiches des bâtiments : \(skipped) ressources différentes de celles attendues, ignorées.", "Building posters: \(skipped) resources differ from the expected ones; skipped.")) }
        do {
            try fm.createDirectory(atPath: overrides, withIntermediateDirectories: true)
            try writeDBPF(out).write(to: URL(fileURLWithPath: dst), options: .atomic)
        } catch { L(tr("Affiches des bâtiments : écriture impossible : \(error)", "Building posters: could not write: \(error)")); return false }
        L(tr("Affiches des bâtiments : mod créé (\(modelCount) modèles, \(imgCount) images).", "Building posters: mod built (\(modelCount) models, \(imgCount) images)."))
        return true
    }

    // MARK: Shaders (patch à plages vérifiées)
    func hexToBytes(_ s: String) -> [UInt8] {
        var out = [UInt8](); out.reserveCapacity(s.count/2)
        var it = s.startIndex
        while it < s.endIndex {
            let nx = s.index(it, offsetBy: 2)
            if let b = UInt8(s[it..<nx], radix: 16) { out.append(b) }
            it = nx
        }
        return out
    }
    func shaderRanges(_ id: String) -> [(Int,[UInt8],[UInt8])]? {
        if id == "sunreflect" { return binaryShaderRanges("sun_reflect_patch.bin") }
        if id == "sunreflect_old" { return binaryShaderRanges("sun_reflect_patch_old.bin") }   // version 1.5.0/1.5.1
        let patchFiles = ["shader_patches.json", "hdr_tonemap_patch.json"]
        var entry: [String:Any]?
        for file in patchFiles {
            let p = (bundleRes as NSString).appendingPathComponent(file)
            guard let d = FileManager.default.contents(atPath: p),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String:Any] else { continue }
            if let found = obj[id] as? [String:Any] { entry = found; break }
        }
        guard let ranges = entry?["ranges"] as? [[Any]] else { return nil }
        var out = [(Int,[UInt8],[UInt8])]()
        for r in ranges {
            guard r.count == 3, let off = r[0] as? Int, let f = r[1] as? String, let t = r[2] as? String else { return nil }
            out.append((off, hexToBytes(f), hexToBytes(t)))
        }
        return out
    }
    // Format binaire compressé (DEFLATE brut) : "TS3P", u32 n, puis n × (u64 off, u32 len, from[len], to[len]).
    func binaryShaderRanges(_ file: String) -> [(Int,[UInt8],[UInt8])]? {
        let p = (bundleRes as NSString).appendingPathComponent(file)
        guard let z = FileManager.default.contents(atPath: p),
              let raw = try? (z as NSData).decompressed(using: .zlib) as Data else { return nil }
        let b = [UInt8](raw)
        guard b.count >= 8, b[0..<4] == [0x54,0x53,0x33,0x50][0..<4] else { return nil }
        func u(_ at: Int, _ n: Int) -> Int { var v = 0; for i in (0..<n).reversed() { v = v << 8 | Int(b[at+i]) }; return v }
        let n = u(4, 4); var at = 8; var out = [(Int,[UInt8],[UInt8])]()
        out.reserveCapacity(n)
        for _ in 0..<n {
            guard at + 12 <= b.count else { return nil }
            let off = u(at, 8), len = u(at+8, 4); at += 12
            guard at + 2*len <= b.count else { return nil }
            out.append((off, Array(b[at..<at+len]), Array(b[at+len..<at+2*len]))); at += 2*len
        }
        return at == b.count ? out : nil
    }
    // Retire sunreflect seulement s'il est réellement posé (sinon ses plages communes avec frostwindows paraissent « incompatibles »).
    func removeSunReflect(_ contents: String) -> Bool {
        var ok = true
        for id in ["sunreflect", "sunreflect_old"] {   // l'ancienne version (1.5.0/1.5.1) est retirée aussi, pour passer à la nouvelle
            guard let r = shaderRanges(id), let data = FileManager.default.contents(atPath: shaderPath(contents)),
                  checkShader(data, r, install: false) == .needsApply else { continue }
            ok = patchShader(contents, id, install: false) && ok
        }
        return ok
    }
    func shaderPath(_ contents: String) -> String {
        (contents as NSString).appendingPathComponent("Resources/Shaders_metal.precomp")
    }
    enum ShaderState { case needsApply, already, incompatible }
    func checkShader(_ data: Data, _ ranges: [(Int,[UInt8],[UInt8])], install: Bool) -> ShaderState {
        var anyToDo = false
        for (off, f, t) in ranges {
            let want = install ? f : t
            let other = install ? t : f
            guard off + f.count <= data.count else { return .incompatible }
            let cur = Array(data[off..<off+f.count])
            if cur == want { anyToDo = true }
            else if cur == other { /* déjà fait pour cette plage */ }
            else { return .incompatible }
        }
        return anyToDo ? .needsApply : .already
    }
    func patchShader(_ contents: String, _ id: String, install: Bool) -> Bool {
        guard let ranges = shaderRanges(id) else { L(tr("données shader absentes pour \(id).", "Shader data missing for \(id).")); return false }
        let path = shaderPath(contents)
        guard var data = FileManager.default.contents(atPath: path) else { L(tr("Shaders_metal.precomp introuvable.", "Shaders_metal.precomp not found.")); return false }
        switch checkShader(data, ranges, install: install) {
        case .already: L(tr("Shader \(id) : déjà dans l'état voulu.", "Shader \(id): already in the requested state.")); return true
        case .incompatible:
            L(tr("Shader \(id) : INCOMPATIBLE avec ta version du jeu (octets différents) : non appliqué, rien touché.", "Shader \(id): incompatible with this game version (bytes differ); no changes made."))
            return false
        case .needsApply: break
        }
        // sauvegarde une seule fois du fichier shader d'origine
        let bdir = (supportDir as NSString).appendingPathComponent("backup")
        try? FileManager.default.createDirectory(atPath: bdir, withIntermediateDirectories: true)
        let shBK = (bdir as NSString).appendingPathComponent("Shaders_metal.precomp.orig")
        if !FileManager.default.fileExists(atPath: shBK) { try? data.write(to: URL(fileURLWithPath: shBK)); L(tr("Sauvegarde shaders créée.", "Shader backup created.")) }
        for (off, f, t) in ranges {
            let want = install ? t : f   // valeur cible
            let from = install ? f : t
            let cur = Array(data[off..<off+f.count])
            if cur == from { data.replaceSubrange(off..<off+from.count, with: want) }
        }
        do { try data.write(to: URL(fileURLWithPath: path)); L(install ? tr("Shader \(id) appliqué.", "Shader \(id) applied.") : tr("Shader \(id) retiré.", "Shader \(id) removed.")) ; return true }
        catch { L(tr("écriture shader: \(error)", "Writing shader: \(error)")); return false }
    }

    // Fichiers de réglages du jeu (GraphicsRules.sgr, Sims3.ini) : remplacements de texte vérifiés, aller-retour exact.
    let configPatches: [(id: String, json: String)] = [("gfxrules", "gfx_rules_patch.json"), ("perfini", "perf_ini_patch.json"), ("nobloom", "no_bloom_patch.json")]
    func configPatch(_ json: String) -> (file: String, pairs: [(String, String)])? {
        let p = (bundleRes as NSString).appendingPathComponent(json)
        guard let d = FileManager.default.contents(atPath: p),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let file = obj["file"] as? String,
              let pairs = obj["pairs"] as? [[String]] else { return nil }
        return (file, pairs.compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil })
    }
    func occurrences(_ text: String, _ s: String) -> Int { text.components(separatedBy: s).count - 1 }
    func gfxState(_ text: String, _ pairs: [(String, String)], install: Bool) -> ShaderState {
        var todo = false
        for (o, n) in pairs {
            let from = install ? o : n, to = install ? n : o
            if occurrences(text, from) == 1 && occurrences(text, to) == 0 { todo = true }
            else if occurrences(text, to) == 1 && occurrences(text, from) == 0 { }
            else { return .incompatible }
        }
        return todo ? .needsApply : .already
    }
    func patchConfig(_ contents: String, _ json: String, install: Bool) -> Bool {
        guard let cp = configPatch(json) else { L(tr("données \(json) absentes.", "\(json) data missing.")); return false }
        let pairs = cp.pairs, name = (cp.file as NSString).lastPathComponent
        let path = (contents as NSString).appendingPathComponent(cp.file)
        guard var text = try? String(contentsOfFile: path, encoding: .utf8) else { L(tr("\(name) introuvable.", "\(name) not found.")); return false }
        switch gfxState(text, pairs, install: install) {
        case .already: return true
        case .incompatible:
            L(tr("\(name) différent de celui attendu : non modifié.", "\(name) differs from the expected version; not modified."))
            return false
        case .needsApply: break
        }
        let bdir = (supportDir as NSString).appendingPathComponent("backup")
        try? FileManager.default.createDirectory(atPath: bdir, withIntermediateDirectories: true)
        let bk = (bdir as NSString).appendingPathComponent(name + ".orig")
        if !FileManager.default.fileExists(atPath: bk) { try? FileManager.default.copyItem(atPath: path, toPath: bk) }
        for (o, n) in pairs {
            let from = install ? o : n, to = install ? n : o
            if occurrences(text, from) == 1 { text = text.replacingOccurrences(of: from, with: to) }
        }
        do { try text.write(toFile: path, atomically: true, encoding: .utf8)
            L(install ? tr("\(name) : réglages Apple Silicon appliqués.", "\(name): Apple Silicon settings applied.") : tr("\(name) : réglages d'origine remis.", "\(name): original settings restored."))
            return true }
        catch { L(tr("écriture \(name) : \(error)", "Writing \(name): \(error)")); return false }
    }

    func apply() {
        guard !gamePath.isEmpty, let contents = innerContents(gamePath) else { L(tr("Chemin du jeu invalide.", "Invalid game path.")); return }
        busy = true; result = nil
        DispatchQueue.global().async {
            var ok = true
            let anyNative = self.nativeIds.contains { self.enabled[$0] ?? false }
            if anyNative { ok = self.applyNative(contents) && ok }
            else { self.revertNative(contents) } // aucun natif coché => on nettoie le natif
            let anyPkg = self.packageFiles.keys.contains { self.enabled[$0] ?? false }
            let anyOvr = self.overrideFiles.keys.contains { self.enabled[$0] ?? false }
            let wavesOn = self.enabled["oceanwaves"] ?? false
            let postersOn = self.enabled["posters"] ?? false
            let modsReady = !(anyPkg || anyOvr || wavesOn || postersOn) || self.ensureModsSetup()
            if !modsReady { ok = false }
            for id in self.packageFiles.keys where modsReady || !(self.enabled[id] ?? false) { ok = self.applyPackage(id, install: self.enabled[id] ?? false) && ok }
            for id in self.overrideFiles.keys where modsReady || !(self.enabled[id] ?? false) { ok = self.applyOverride(id, install: self.enabled[id] ?? false) && ok }
            if modsReady || !wavesOn { ok = self.applyWaves(contents, install: wavesOn) && ok }
            if modsReady || !postersOn { ok = self.applyPosters(contents, install: postersOn) && ok }
            // sunreflect s'applique par-dessus frostwindows (plages communes) : retiré avant, posé après.
            // Il partage des octets avec frostwindows et redpool : toujours retiré d'abord, reposé à la fin.
            let sunOn = (self.enabled["sunreflect"] ?? false) && (self.enabled["frostwindows"] ?? false) && (self.enabled["redpool"] ?? false)
            if (self.enabled["sunreflect"] ?? false) && !sunOn { self.L(tr("Éclairage bleuté : nécessite « Vitres givrées qui clignotent » et « Piscines rouges », non appliqué.", "Bluish lighting: requires \u{201C}Flickering frosted windows\u{201D} and \u{201C}Red pools\u{201D}; not applied.")); ok = false }
            ok = self.removeSunReflect(contents) && ok
            // Ancien « Correction flash rose » (1.0 à 1.5.2) : ne corrigeait rien et neutralisait un shader d'objets normal.
            // Retiré automatiquement ; le vrai flash rouge est corrigé par « Flash rouge sur les gros lots » (natif).
            _ = self.patchShader(contents, "redflash", install: false)
            for id in ["redpool","frostwindows"] { ok = self.patchShader(contents, id, install: self.enabled[id] ?? false) && ok }
            if sunOn { ok = self.patchShader(contents, "sunreflect", install: true) && ok }
            for c in self.configPatches { ok = self.patchConfig(contents, c.json, install: self.enabled[c.id] ?? false) && ok }
            // La sélection des SP et EP vit dans la bibliothèque du lanceur : elle installe aussi « Réparation du lanceur ».
            let packOn = self.enabled["packselect"] ?? false
            if packOn && !(self.enabled["launcherfix"] ?? false) {
                self.L(tr("Sélection des SP et EP : « Réparation du lanceur » est installée aussi.", "EP and SP selection: \u{201C}Launcher repair\u{201D} is installed too."))
                DispatchQueue.main.async { self.enabled["launcherfix"] = true }
            }
            ok = self.applyLauncherFix(install: (self.enabled["launcherfix"] ?? false) || packOn) && ok
            ok = self.applyPackSelect(install: packOn) && ok
            self.clearCaches()
            self.L(ok ? tr("Terminé. Relance le jeu pour voir les changements.", "Done. Restart the game to see the changes.")
                      : tr("Échec : au moins un correctif n'a pas pu être appliqué (voir ci-dessus).", "Failed: at least one fix could not be applied (see above)."))
            let r = ok; DispatchQueue.main.async { self.busy = false; self.result = r; if r { self.showThanks = true } }
        }
    }

    func launchGame() {
        let workspace = NSWorkspace.shared
        let defaultURL = URL(fileURLWithPath: "/Applications/EA app.app")
        let appURL = workspace.urlForApplication(withBundleIdentifier: "com.ea.mac.eaapp")
            ?? (FileManager.default.fileExists(atPath: defaultURL.path) ? defaultURL : nil)
        guard let appURL = appURL else {
            L(tr("EA app est introuvable. Installe EA app pour lancer le jeu.", "EA app was not found. Install EA app to launch the game."))
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = tr("EA app introuvable", "EA app not found")
                alert.informativeText = tr("Installe EA app, puis lance Les Sims 3 depuis ta bibliothèque.", "Install EA app, then launch The Sims 3 from your library.")
                alert.runModal()
            }
            return
        }
        workspace.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error = error {
                self.L(tr("Impossible d’ouvrir EA app : ", "Could not open EA app: ") + error.localizedDescription)
                DispatchQueue.main.async {
                    let alert = NSAlert(error: error)
                    alert.messageText = tr("Impossible d’ouvrir EA app", "Could not open EA app")
                    alert.runModal()
                }
            } else {
                self.L(tr("EA app ouverte. Lance Les Sims 3 depuis ta bibliothèque.", "EA app opened. Launch The Sims 3 from your library."))
            }
        }
    }

    func revertAll() {
        guard !gamePath.isEmpty, let contents = innerContents(gamePath) else { L(tr("Chemin du jeu invalide.", "Invalid game path.")); return }
        busy = true; result = nil
        DispatchQueue.global().async {
            var ok = true
            self.revertNative(contents)
            for id in self.packageFiles.keys { ok = self.applyPackage(id, install: false) && ok }
            for id in self.overrideFiles.keys { ok = self.applyOverride(id, install: false) && ok }
            ok = self.applyWaves(contents, install: false) && ok
            ok = self.applyPosters(contents, install: false) && ok
            ok = self.removeSunReflect(contents) && ok
            for id in ["frostwindows","redflash","redpool"] { ok = self.patchShader(contents, id, install: false) && ok }
            for c in self.configPatches { ok = self.patchConfig(contents, c.json, install: false) && ok }
            ok = self.applyLauncherFix(install: false) && ok
            ok = self.applyPackSelect(install: false) && ok
            self.clearCaches()
            self.L(ok ? tr("Tout est revenu à l'origine.", "Everything has been restored to its original state.")
                      : tr("Échec : au moins un élément n'a pas pu être remis à l'origine (voir ci-dessus).", "Failed: at least one item could not be restored (see above)."))
            let r = ok; DispatchQueue.main.async { self.busy = false; self.result = r }
        }
    }
}

// MARK: - UI

// Hauteur adaptée à l'écran (MacBook 13–14 pouces compris), la liste des correctifs défile si besoin.
let windowHeight: CGFloat = {
    let avail = NSScreen.main?.visibleFrame.height ?? 800
    return max(480, min(820, avail - 60))
}()

struct Plumbob: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

struct ContentView: View {
    @StateObject var eng = Engine()
    @State private var showingAbout = false
    @State private var showLog = false
    @State private var selectedSection = 0
    private let blue = Color(red: 0.05, green: 0.27, blue: 0.46)
    private let green = Color(red: 0.29, green: 0.61, blue: 0.12)
    private let sections = Category.allCases
    private let gameplaySection = Category.gameplay.rawValue

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Plumbob().fill(LinearGradient(colors: [Color(red: 0.77, green: 0.95, blue: 0.31), green, Color(red: 0.10, green: 0.37, blue: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 23, height: 43).shadow(color: .black.opacity(0.25), radius: 2, y: 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("TS3 Mac Fixer").font(.system(size: 22, weight: .bold, design: .rounded))
                    Text(tr("Correctifs pour Les Sims 3 (64 bits et Metal)", "Fixes for The Sims 3 (64-bit and Metal)")).font(.system(size: 12, weight: .medium)).opacity(0.9)
                }
                Spacer()
                Button(action: { showingAbout = true }) {
                    HStack(spacing: 6) {
                        Text("v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")).font(.system(size: 12, weight: .semibold, design: .rounded))
                        Image(systemName: "questionmark.circle").font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(Color.white.opacity(0.15)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.6), lineWidth: 1))
                    .contentShape(Capsule())
                }
                    .buttonStyle(.plain).help(tr("À propos", "About"))
            }
            .foregroundColor(.white).padding(.horizontal, 22).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [blue, Color(red: 0.06, green: 0.43, blue: 0.62)], startPoint: .leading, endPoint: .trailing))

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("CORRECTIFS", "FIXES")).font(.system(size: 10, weight: .bold)).foregroundColor(blue.opacity(0.75)).padding(.horizontal, 12).padding(.bottom, 5)
                    ForEach(0..<sections.count, id: \.self) { index in
                        Button(action: { selectedSection = index }) {
                            HStack(spacing: 10) {
                                Image(systemName: sections[index].icon).frame(width: 18)
                                Text(sections[index].title).font(.system(size: 13, weight: selectedSection == index ? .bold : .medium))
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 12).padding(.vertical, 10)
                                .foregroundColor(selectedSection == index ? .white : blue)
                                .background(selectedSection == index ? blue : Color.clear).cornerRadius(7)
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                    Button(action: { showLog.toggle() }) {
                        Label(tr("Journal", "Log"), systemImage: "text.alignleft")
                            .font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .foregroundColor(blue).background(showLog ? Color.white.opacity(0.8) : Color.clear).cornerRadius(7)
                    }.buttonStyle(.plain)
                }
                .padding(12).frame(width: 190).frame(maxHeight: .infinity, alignment: .top)
                .background(Color(red: 0.85, green: 0.92, blue: 0.95))

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tr("JEU SÉLECTIONNÉ", "SELECTED GAME")).font(.system(size: 10, weight: .bold)).foregroundColor(blue)
                        HStack(spacing: 8) {
                            TextField(tr("Chemin de Sims3Launcher.app", "Path to Sims3Launcher.app"), text: $eng.gamePath).textFieldStyle(.roundedBorder)
                            Button(tr("Parcourir…", "Browse…")) { pick() }
                            Button(tr("Détecter", "Detect")) { eng.autodetect() }
                        }
                    }
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(sections[selectedSection].title).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundColor(blue)
                            Text(sections[selectedSection].subtitle + " " + tr("Coche les correctifs à appliquer.", "Select the fixes to apply.")).font(.system(size: 12)).foregroundColor(Color(red: 0.28, green: 0.34, blue: 0.38))
                        }
                        Spacer()
                    }
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(FIXES.filter { $0.category.rawValue == selectedSection }) { fix in
                                VStack(alignment: .leading, spacing: 5) {
                                    Toggle(isOn: Binding(get: { fixAvailable(fix.id) && (eng.enabled[fix.id] ?? false) }, set: { eng.enabled[fix.id] = $0 })) {
                                        HStack(spacing: 7) {
                                            Text(fix.name).font(.system(size: 14, weight: .semibold)).foregroundColor(Color(red: 0.12, green: 0.17, blue: 0.20))
                                            Text(methodLabel(fix.kind)).font(.system(size: 10, weight: .semibold)).foregroundColor(Color(red: 0.25, green: 0.38, blue: 0.47))
                                                .padding(.horizontal, 6).padding(.vertical, 2).background(Color(red: 0.88, green: 0.93, blue: 0.96)).cornerRadius(4)
                                            if !fixAvailable(fix.id) {
                                                Text(tr("Uniquement compatible Apple Silicon", "Apple Silicon only")).font(.system(size: 10, weight: .bold)).foregroundColor(Color(red: 0.40, green: 0.40, blue: 0.42))
                                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color(red: 0.90, green: 0.90, blue: 0.91)).cornerRadius(4)
                                            }
                                            if fix.beta {
                                                Text(tr("bêta", "beta")).font(.system(size: 10, weight: .bold)).foregroundColor(Color(red: 0.48, green: 0.27, blue: 0.04))
                                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color(red: 1, green: 0.91, blue: 0.76)).cornerRadius(4)
                                            }
                                        }
                                    }.toggleStyle(.checkbox).disabled(!fixAvailable(fix.id))
                                    if !fix.detail.isEmpty {
                                        md(fix.detail).font(.system(size: 12)).foregroundColor(Color(red: 0.30, green: 0.36, blue: 0.40))
                                            .fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
                                    }
                                    if fix.id == "colors" {
                                      Group {
                                        VStack(alignment: .leading, spacing: 7) {
                                            HStack(alignment: .top, spacing: 8) {
                                                Image(systemName: "keyboard")
                                                md(tr("En jeu, appuie sur **Ctrl + Option + C** pour passer au style suivant. Le nom du style est annoncé et ton choix est gardé pour les parties suivantes.", "In game, press **Control + Option + C** to switch to the next style; after Soft glow it goes back to the game's original colours. The style's name is announced and your choice is kept for your next sessions."))
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            VStack(alignment: .leading, spacing: 2) {
                                                ForEach((tr("**Couleurs d'origine** : le rendu du jeu, sans filtre.  \n**HD** : image plus nette et plus détaillée, avec plus de relief et des couleurs justes.  \n**Éclatant** : couleurs vives et chaudes, image nette.  \n**Cartoon** : contours fins, couleurs chaudes et vives, dans l'esprit des Sims 4.  \n**Noir et blanc** : façon film argentique, contrasté.  \n**Sépia** : façon photo ancienne, tons bruns et crème.  \n**Doux et lumineux** : léger halo autour des zones claires, couleurs naturelles.",
                                                  "**Original colours**: the game's own picture, no filter.  \n**HD**: sharper, more detailed picture, with more depth and natural colours.  \n**Vivid**: bright, warm colours, sharp picture.  \n**Cartoon**: thin outlines, warm and bright colours, in the spirit of The Sims 4.  \n**Black and white**: film look, high contrast.  \n**Sepia**: old photo look, brown and cream tones.  \n**Soft glow**: light halo around bright areas, natural colours.")).components(separatedBy: "  \n"), id: \.self) { line in md(line).fixedSize(horizontal: false, vertical: true) }
                                            }
                                                .fixedSize(horizontal: false, vertical: true).padding(.leading, 24)
                                        }
                                        .font(.system(size: 12))
                                        .foregroundColor(Color(red: 0.15, green: 0.29, blue: 0.38))
                                        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color(red: 0.88, green: 0.93, blue: 0.96)).cornerRadius(6)
                                        .padding(.leading, 20)
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: "exclamationmark.triangle.fill")
                                            md(tr("**Attention :** l'appareil photo du jeu (captures d'écran faites dans le jeu) enregistre l'image sans le style choisi. Pour garder le style sur une capture, utilise celle du Mac : **Cmd + Maj + 3** ou **Cmd + Maj + 4**.", "**Note:** the game's own camera (screenshots taken in the game) saves the picture without the chosen style. To keep the style in a screenshot, use the Mac's: **Command + Shift + 3** or **Command + Shift + 4**."))
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        .font(.system(size: 12))
                                        .foregroundColor(Color(red: 0.48, green: 0.27, blue: 0.04))
                                        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color(red: 1, green: 0.91, blue: 0.76)).cornerRadius(6)
                                        .padding(.leading, 20)
                                      }.opacity(fixAvailable(fix.id) ? 1 : 0.45)
                                    }
                                    if fix.id == "windowlight" {
                                        HStack(alignment: .top, spacing: 8) {
                                            Image(systemName: "exclamationmark.triangle.fill")
                                            md(tr("**Attention :** si vous utilisez [More Light Coming Through Windows](https://modthesims.info/d/573035/more-light-coming-through-windows.html), retirez ce mod pour éviter de cumuler les effets.", "**Warning:** if you use [More Light Coming Through Windows](https://modthesims.info/d/573035/more-light-coming-through-windows.html), remove that mod to avoid stacking the effects."))
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        .font(.system(size: 12))
                                        .foregroundColor(Color(red: 0.48, green: 0.27, blue: 0.04))
                                        .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color(red: 1, green: 0.91, blue: 0.76)).cornerRadius(6)
                                        .padding(.leading, 20)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12).background(Color.white)
                                Divider().padding(.leading, 36).background(Color.white)
                            }
                            if selectedSection == gameplaySection {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(tr("MOD CONSEILLÉ", "RECOMMENDED MOD"))
                                        .font(.system(size: 11, weight: .bold)).foregroundColor(blue)
                                    Link("simler90’s Gameplay Core Mod", destination: URL(string: "https://modthesims.info/d/659969/simler90-s-gameplay-core-mod.html")!)
                                        .font(.system(size: 14, weight: .semibold))
                                    Text(tr("Ce mod corrige beaucoup d’erreurs de gameplay et permet un meilleur déroulement de la simulation dans Les Sims 3.", "This mod fixes many gameplay errors and helps The Sims 3 simulation run more smoothly."))
                                        .font(.system(size: 12)).foregroundColor(Color(red: 0.30, green: 0.36, blue: 0.40))
                                        .fixedSize(horizontal: false, vertical: true)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
                                    .background(Color(red: 0.94, green: 0.97, blue: 0.98))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(selectedSection == gameplaySection ? Color(red: 0.94, green: 0.97, blue: 0.98) : Color.white).cornerRadius(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(red: 0.78, green: 0.85, blue: 0.88)))
                    if showLog {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text(tr("Journal", "Log")).font(.system(size: 12, weight: .bold)).foregroundColor(blue)
                                Spacer()
                                if eng.busy { ProgressView().scaleEffect(0.6).frame(height: 14) }
                                else if let ok = eng.result {
                                    Label(ok ? tr("Terminé", "Done") : tr("Échec", "Failed"),
                                          systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .font(.system(size: 12, weight: .semibold)).foregroundColor(ok ? .green : .red)
                                }
                            }
                            ScrollView {
                                Text(eng.log.isEmpty ? tr("Les opérations apparaîtront ici.", "Activity will appear here.") : eng.log)
                                    .font(.system(size: 11, design: .monospaced)).foregroundColor(Color(red: 0.25, green: 0.31, blue: 0.34))
                                    .frame(maxWidth: .infinity, alignment: .leading).selectableText()
                            }.frame(height: 76).padding(8).background(Color.white).cornerRadius(6)
                        }
                    }
                    HStack(spacing: 10) {
                        Button(action: { showLog = true; eng.apply() }) { Text(tr("Appliquer les correctifs", "Apply fixes")).frame(minWidth: 170) }
                            .prominentButton(tint: blue).controlSize(.large).disabled(eng.busy || eng.gamePath.isEmpty)
                        Button(action: { showLog = true; eng.revertAll() }) { Text(tr("Tout annuler", "Revert all")).frame(minWidth: 170) }
                            .prominentButton(tint: Color(red: 0.93, green: 0.50, blue: 0.10)).controlSize(.large).disabled(eng.busy || eng.gamePath.isEmpty)
                        Spacer(minLength: 8)
                        Button(action: { eng.launchGame() }) { Label(tr("Ouvrir EA app", "Open EA app"), systemImage: "play.fill") }
                            .prominentButton(tint: green).controlSize(.large).disabled(eng.busy)
                    }
                }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color(red: 0.94, green: 0.97, blue: 0.98))
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, idealWidth: 900, maxWidth: .infinity, minHeight: 520, idealHeight: windowHeight, maxHeight: .infinity)
        .preferredColorScheme(.light)
        .onAppear { eng.autodetect() }
        .sheet(isPresented: $showingAbout) { AboutView(show: $showingAbout) }
        .sheet(isPresented: $eng.showThanks) { ThanksView(show: $eng.showThanks) }
    }

    func pick() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.canChooseFiles = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let u = panel.url {
            if eng.innerContents(u.path) != nil { eng.gamePath = u.path; eng.L(tr("Jeu sélectionné : ", "Game selected: ") + u.path); eng.detectState() }
            else { eng.L(tr("Ce n'est pas une install TS3 valide : ", "Not a valid TS3 install: ") + u.path) }
        }
    }
}

struct AboutView: View {
    @Binding var show: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "wrench.and.screwdriver.fill").font(.largeTitle).foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("TS3 Mac Fixer").font(.title2.bold())
                    Text(tr("Correctifs pour Les Sims 3 macOS 64-bit & Metal",
                            "Fixes for The Sims 3 macOS 64-bit & Metal")).font(.caption).foregroundColor(.secondary)
                }
            }
            Text(.init(tr("by [VHSmodding](https://github.com/VHSMODDING)",
                          "by [VHSmodding](https://github.com/VHSMODDING)")))
            Divider()
            Text(tr("Cet outil modifie ta propre copie du jeu et tout est réversible (« Tout annuler »).",
                    "This tool modifies your own copy of the game and everything is reversible (\"Revert all\").")).font(.callout)
            VStack(spacing: 8) {
                KofiSupport()
                OtterSupport()
                Button(action: { show = false }) {
                    Text(tr("Fermer","Close")).frame(maxWidth: .infinity)
                }.controlSize(.large)
            }
            BrandLine().padding(.top, 2)
        }
        .padding(20).frame(width: 440)
    }
}

// Mention de marque, en bas de « À propos » et de la pop-up de remerciement.
struct BrandLine: View {
    var body: some View {
        Text("TS3 Mac Fixer, a LutraLink\u{2122} product")
            .font(.system(size: 11, weight: .medium)).foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

// Bouton à fond plein de couleur fixe (ne dépend ni de la couleur d'accent ni de la fenêtre active).
struct FilledButton: ButtonStyle {
    let color: Color
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold)).foregroundColor(.white)
            .padding(.vertical, 7).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 7).fill(color.opacity(configuration.isPressed ? 0.75 : 1)))
            .opacity(enabled ? 1 : 0.5).contentShape(RoundedRectangle(cornerRadius: 7))
    }
}

// Encadré Ko-fi (À propos et pop-up de remerciement).
struct KofiSupport: View {
    private let violet = Color(red: 0.45, green: 0.28, blue: 0.68)
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Text("☕").font(.system(size: 26))
                Text(tr("Si tu veux soutenir mon travail, tu peux m'acheter un café.",
                        "If you'd like to support my work, you can buy me a coffee."))
                    .font(.callout).foregroundColor(Color(red: 0.28, green: 0.17, blue: 0.44))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: { if let u = URL(string: "https://ko-fi.com/vhsmodding") { NSWorkspace.shared.open(u) } }) {
                Text(tr("Soutenir sur Ko-fi","Support on Ko-fi")).frame(maxWidth: .infinity)
            }.buttonStyle(FilledButton(color: violet))
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.93, green: 0.90, blue: 0.98)).cornerRadius(8)
    }
}

// Encadré « soutenir la préservation des loutres » (À propos et pop-up de remerciement).
struct OtterSupport: View {
    private let green = Color(red: 0.16, green: 0.45, blue: 0.24)
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Text("🦦🌿").font(.system(size: 26))
                Text(tr("Tu peux aussi faire un don pour préserver les loutres et leurs précieux écosystèmes.",
                        "You can also donate to help protect otters and their precious ecosystems."))
                    .font(.callout).foregroundColor(Color(red: 0.12, green: 0.30, blue: 0.17))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: { if let u = URL(string: "https://ottershop.co.uk/products/donate-to-iosf?_su_rec=P6FgkTIsrzPG1xdSma5-zVwzRDEevBFncXkMyJ1z_dTm60kZN-g57CsWw-Lw39SmRCEpMB6NvHxZawLF9n4tEJHRQWXzj2gFzgmypMZDc9A_coqpUI6RZItbFRgLa8q_adnI6pScncrUyFiWhiL2V7mLIriRRM_CcRSjG-u4cZZsDvGhjh6zgaF_7jyko8d_KJdJB0F2VRq-h-6q-Xbi_WX0my_z9EsfAQfQjeOs5kWJWsn0WUjHZFshVo0waZHSvUoC-CBrNmgJEL4r9LuszsCpBAMYgbBL5Ur9x9oAjs7UKI26aefGrpi6M1fz-OuL51Erb9UgLWpUicr_R8UtL8emR8TbMn67XQ&_su_rec_id=0563a1ab-d2e9-4e58-b0b3-4e824ecb3a9d-1796917960&variant=55484897427839") { NSWorkspace.shared.open(u) } }) {
                Text(tr("Donner pour les loutres", "Donate for otters")).frame(maxWidth: .infinity)
            }.buttonStyle(FilledButton(color: green))
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.89, green: 0.95, blue: 0.89)).cornerRadius(8)
    }
}

// Pop-up affichée quand « Appliquer les correctifs » a réussi.
struct ThanksView: View {
    @Binding var show: Bool
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "heart.fill").font(.system(size: 34)).foregroundColor(Color(red: 0.86, green: 0.25, blue: 0.33))
            Text(tr("Correctifs appliqués !", "Fixes applied!")).font(.title2.bold())
            Text(tr("Merci beaucoup d'utiliser TS3 Mac Fixer, cela a été un très long travail ! Envisagez de me soutenir si vous le pouvez :-)",
                    "Thank you so much for using TS3 Mac Fixer, it has been a very long piece of work! Please consider supporting me if you can :-)"))
                .font(.callout).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                KofiSupport()
                OtterSupport()
                Button(action: { show = false }) {
                    Text(tr("Fermer","Close")).frame(maxWidth: .infinity)
                }.controlSize(.large).keyboardShortcut(.cancelAction)
            }
            BrandLine()
        }
        .padding(24).frame(width: 400)
    }
}

@main struct TS3MacFixesApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
