
# TS3 Mac Fixer

A macOS tool for applying fixes to your own installation of **The Sims 3 64-bit & Metal**. The app supports Apple Silicon and Intel Macs running macOS 11 Big Sur or later. On Big Sur, links in descriptions show as plain text and buttons use the standard style; the fixes are the same.

The app follows the Mac’s preferred language. It supports English, French, German, Spanish, Italian, Portuguese, Dutch, Danish, Finnish, Norwegian Bokmål, Swedish, Polish, Czech, Hungarian, Greek and Russian. Other languages fall back to English. The climbing wall uses the game’s language.

## Installation and use

1. Download the DMG from Releases, open it and drag TS3 Mac Fixer into Applications.
2. The first time, right-click the app and choose **Open**.
3. Let the app detect the game, or use **Browse** to select `Sims3Launcher.app` or the game's inner `The Sims 3.app`. The app searches Applications subfolders (including `EA Games`) and uses Spotlight to find indexed installations elsewhere.
4. Select the fixes you want, click **Apply**, then restart the game. Launch the game once before applying package fixes so that its Documents folder exists.
5. Use **Revert all** to remove the fixes and restore the backed-up native game files.

With the **Launcher repair** fix applied, start the launcher from the EA app whenever you want to install a `.Sims3Pack`. The game only accepts an install request while it can see the EA session, and that session reaches it through the launcher the EA app started. Everything else in the launcher works however you start it.

## Important – Please read before applying fixes

> [!WARNING]
> Some fixes may be incompatible with Tiny UI Fix or other third-party mods.
> You do not need to enable every available fix or reorganize your entire Mods folder.
> Choose only the options that suit your setup and needs.

The fixes work well on my personal setup, a Mac with an Apple M1 Pro and 32 GB of RAM. I mainly use the standard fixes alongside several NRaas mods, including PortraitPanel and Relativity etc.

However, every game installation, hardware configuration and mod collection is different. Compatibility with every existing mod cannot be guaranteed.

If you experience crashes, graphical glitches, performance issues or unexpected behavior:

- Disable individual fixes to identify potential conflicts.
- Review or adjust your installed mods if necessary.
- If you use Tiny UI Fix, follow the compatibility instructions provided in the Ocean + insects clicking section.
- Use **Revert all** if you need to restore the original game files.

**Remember that all fixes are optional. More fixes do not necessarily mean better performance or stability.**

## Included fixes

Fixes are grouped by what they do. In the app, a small label next to each fix shows how it works: *native library* (code loaded into the game), *mod* (a package in your Mods folder), *mod built from your game*, *shader* (patched game shader), *game setting* (edited settings file) or *launcher*.

### Screen

- **Native macOS resolutions** adds display sizes such as 1512×982 and 1728×1117, including Apple Silicon screen sizes.
- **Fullscreen** makes the game window cover the display.
- **Anisotropic filtering** (beta) sharpens floors, roads and walls viewed at an angle (16x on mipmapped world textures only; the interface, full-screen effects and shadow maps are left untouched).
- **Steady frame pacing** (off by default) on displays above 75 Hz (ProMotion 120 Hz, 144 Hz...): each frame stays on screen for a whole number of refreshes (60 fps on 120 Hz, 72 fps on 144 Hz) instead of alternating, which stutters when the game runs faster than that. No effect on 60 Hz displays or on macOS 11. It replaces the former *Triple buffering* option, which had no effect (the game already uses three drawables); if that option was on, steady frame pacing is turned on instead.

### Visual bugs

- **Invisible ocean waves** brings back the animated waves placed along beaches (the `oceanSurf*` effects placed in Create a World) and the wakes of boats and the mermaid (Island Paradise), which use the same draw mode. These particles use a draw mode that paints them onto the water surface, and on Metal that mode draws nothing; only 113 of the game's 14,502 particle emitters use it. The fix reads the effects table from your own `DeltaBuild0.package`, switches those 113 emitters to the normal particle draw mode (one byte each), and saves the result as `TS3Mac_OceanWaves.package` in `Mods/Overrides`. No EA file is shipped with the app: it only contains the positions of the bytes to change, and it checks that every one of them has the expected value before writing anything. The waves blend into the water slightly less softly than on Windows. Because the package replaces the whole effects table, another mod that replaces that same table would conflict with it.
- **Posters and ads on buildings** brings back the movie posters on the theatre, the large billboards and the signs on community buildings, which otherwise show a grey 16×16 placeholder. The models of these buildings (`MODL`/`MLOD`) point to their pictures with the in-game ad resource type `0x8FFB80F6`; on Mac those resources are never loaded, so the engine falls back to the placeholder. The fix reads the 46 affected models (base game and the expansion delta packages) and the 17 pictures from your own game, changes each picture reference to the ordinary texture type `0x00B2D882`, adds the pictures under that type, and saves the result as `TS3Mac_Affiches.package` in `Mods/Overrides`. No EA file is shipped with the app: `posters_patch.json` only lists the resource keys and the positions of the bytes to change, and every one is checked before writing. A mod that replaces one of the same building models would conflict with it.
- **Red flashing lots fix** stops large red triangles from flashing across the screen when zooming out on big lots or lots with many objects. The game has a per-object pass that draws every object in pure red (the red channel only, from the angle between the surface and the camera); it is meant for an internal off-screen image, but on Metal some of its draws end up in the visible image at high object counts. This pass uses a single shader in the whole game; the fix skips that shader's draws only. Everything else is drawn normally. It replaces the former *Pink flash fix* shader patch, which did not fix the flashes and disabled a normal object shader: **Apply** removes that old patch automatically.
- **Disappearing terrain paint** keeps lot terrain paint visible while painting. On Mac, after each brush stroke the engine uploads a lot paint weight map that contains only the current stroke, so earlier paint vanished and the world ground showed through until the save was reloaded. The fix keeps a copy of the lot's paint weights and merges each upload with it: painted points of the upload are used, empty points keep the existing paint. Limitation: erased or undone paint stays visible until the save is reloaded (the save itself is correct).
- **Walls holed by snowy roads** stops walls from showing the road behind them in winter. On Metal, the game draws an invisible depth pre-pass for snow-covered ground and roads at the wrong depth, so walls behind which a snowy road passes are not drawn. The fix skips only that pre-pass in the on-screen image. Snow and shadows are still drawn normally.
- **Red pools** corrects the red/pink appearance of pool water.
- **Flickering frosted windows** stops community building ("rabbit hole") windows from flickering in winter. The frosted-glass shaders are drawn opaque (frosted glass is already 95% opaque), which removes the order-dependent transparency blending that flickers on Metal. Frost and snow stay visible.
- **Buggy EA eyelashes** removes the broken EA eyelash meshes with a default replacement installed in `Mods/Overrides`. Credit: [Slamyy](https://modthesims.info/m/10188588).

Shader fixes are applied only when the existing bytes match the expected game version; otherwise the file is left untouched.

### Light and colours

- **Bluish lighting and reflections** removes the blue tint of the lighting, indoors and sometimes outdoors. Reflection cube maps are read as neutral grey; the sky ambient light (`DiffuseLightProbe`) keeps 20% of its colour and the lots' light maps (`LightMap`, `LightBasisMap0-3`) keep 15%, the rest becoming a slightly warm white. Requires **Flickering frosted windows** and **Red pools** (Visual bugs), because they patch some of the same shaders.
- **Light propagation** lets lamp light travel through openings such as stairwells and mezzanines and reach walls above foundations. It also softens indoor light halos. Enable the option in **Light and colours**, apply the fixes, then press **Control + Option + E** in game to compare the effect on and off.
- **Brighter interiors** (off by default) increases the light coming in through windows. It scales the width and height of rectangular window light sources, or the radius of circular ones, by 1.8–2.6 depending on the original size, after the light data loads. Downloaded windows that use a compatible light source are included. Other light types are unchanged, and the original package files are untouched. If you use *More Light Coming Through Windows*, remove it so the effects do not stack. The hook only accepts the tested Mac executable; on another build it does nothing.
- **In-game colours** (beta, off by default, Apple Silicon only) changes the look of the 3D picture while you play. Seven styles: *Original colours* (no filter), *HD* (adaptive sharpening, contact shadows read from the scene depth, slightly stronger contrast), *Vivid* (bright, warm colours), *Cartoon* (thin outlines from the scene depth, warm and bright colours, in the spirit of The Sims 4), *Black and white* (film look, slight vignette), *Sepia* (old photo toning: brown shadows, cream highlights, lifted blacks) and *Soft glow* (light halo around bright areas, natural colours; a single pass with eight samples, no extra texture). **Edge Smoothing must be on in the game's graphics options**, otherwise the styles do not show. Press **Control + Option + C** in game to switch to the next style; the style's name is spoken and the choice is saved in `~/Library/Application Support/TS3MacFixes/colors.conf`. The filter reduces sharpening, outlines and contact shadows where a Sim or another object has covered the original surface. The HD style also uses shorter, softer contact shadows. The filter is drawn by the native library inside the scene's render pass, just before the first interface element, so the interface is not affected; it reads the current colour (framebuffer fetch), a matching colour and depth snapshot of the opaque pass, and adds no game file. Screenshots taken with the game's camera are captured without it; macOS screenshots include it. Fine-tuning is possible in `toon.conf` in the same folder (reloaded with **Control + Option + U**).
- **Remove bloom (glow) effect** edits the game's `GraphicsRules.sgr`: it adds `RenderPostProcessEnabled false` to the *On* setting of `AdvancedRendering`, which is the usual Windows tweak ([tutorial](https://www.tumblr.com/annythingsims/104662906911/the-sims-3-removing-bloom-effect)). The image is less washed out, but lamps and car headlights no longer glow and the heat haze in Egypt (World Adventures) disappears. Shadows and the other Advanced Rendering settings are unchanged. Off by default.

### Performance

- **Recommended graphics settings for Apple Silicon** edits the game's `GraphicsRules.sgr`: CPU level set to the highest tier, shadow maps 4096 instead of 2048, texture size threshold 4096, larger intermediate render textures (512/1024), more detailed Sim textures (2048, 2048, 1024, 512), a higher nearby object detail limit (400) and a resource memory cache of about 3.9 GB instead of 200 MB (`MemCacheBudgetValue` 4147483648, the largest value commonly used on Windows; the setting is a 32-bit number, so larger values such as 6 GB are truncated). This keeps more game resources in memory and reduces reloading when moving the camera or changing lots. For the Sim textures and object detail, set **Sim quality to Very High** in the game options.
- **Recommended performance settings for Apple Silicon** edits the game's `Sims3.ini`: more processing time per frame for the simulation, background jobs, resource loading and texture compositing (`[Timeslices]`: SimService 20,20,40,75; JobManager 15,15,35,60; ResourceSystem and TextureCompositor 20,20,50,100, instead of 10,10,25,50), and a resource memory limit of about 3.9 GB (`MemoryUsageLimit` 4176855695, 20 MB by default). This is the configuration counterpart of Smooth Patch's native part, which does not exist on Mac.
- **Silent instruments in jam sessions** (on by default) makes the game read the whole list of instruments sent to its grouped sound player. The 64-bit Mac game writes 16 bytes of location data per instrument but reads only 12, so every instrument after the first was lost. Four instructions are corrected in memory; the game file's code is not changed.
- **Fewer freezes in the simulation** (beta) works inside the game's script engine: script types are sorted by address instead of by name, an endless memory cleanup is skipped, scripts start with a larger memory pool (up to 2 GB, at most one eighth of the Mac's memory) and a needless system call is avoided.
- **Mac audio output at 96,000 Hz** switches the default audio output to 96,000 Hz while the game runs, if the device supports it, and restores the previous rate when you quit.
- **Smooth Patch** installs the included Smooth Patch package for smoother gameplay. Credit: [LazyDuchess](https://modthesims.info/m/10124945).

Each settings change is applied only if the file contains the expected original text, and the original file is backed up and restored by **Revert all**.

### Gameplay and UI

- **Rock Climbing Wall** is an optional script mod for players who own the Store wall. It replaces the interactions that can crash the game with **Climb solo** and **Train on the wall**. Young adults and older Sims use the installed climbing animations. Training builds Athletic skill and Fun for about one Sim hour. Teens can train without animations. Two selectable young adult or older Sims from the same household can race on two free walls less than 10 units apart on the same level. All three activities build Athletic skill and count towards strength training. Race messages are available in French and English. Apply updates the existing `Mods/Packages/TS3MacWallSolo.package` in place. Remove any older `TS3MacClimbingWallFix.package` first. Reverting restores the original interactions, including the risk of a crash.

- **Ocean + insects clicking** restores interaction with the ocean and helps select insects, nanites and sea life. This is a package installed in the game's `Mods/Overrides` folder (migrated from `Packages` when applying). It replaces `UI.dll` and can conflict with other mods that do the same. If using Tiny UI Fix, install this fix first and then run or regenerate Tiny UI Fix. Remove older OceanPickFix or TS3MacInsectPick packages.
- **SF Font Bold** installs a macOS-style font override.

### Launcher

- **Launcher repair** repairs The Sims 3 Launcher itself (`Sims3Launcher.app`), which EA last built against macOS 10.14. A library injected into the launcher fixes five defects:
  - *Crash when opening Downloads, Uploads or Installed Content.* The launcher's table data source encodes each row's thumbnail with the legacy, non-keyed `NSArchiver`. Since macOS 11, `NSImage` can no longer encode that way and raises an uncaught Objective-C exception while the table is drawing, which kills the app. That archive is only ever unarchived by the launcher's own cells a moment later, so the fix passes the image through directly instead of encoding it.
  - *"Install" and "Uninstall" do nothing.* To install or remove a `.Sims3Pack`, the launcher relaunches the game with `-ccinstall` / `-ccuninstall` through `posix_spawn`, and the game refuses those parameters unless it can see the EA session: it hands them to the EA app through an `origin2://game/launch/` URL and exits with code 100010, the EA app passes them back to `Sims3Launcher.app`, which ignores them, and nothing is installed. The EA app gives that session to the launcher as environment variables (`EALicenseToken`, `EALaunchCode`, `EARtPLaunchCode`, `EALsxPort`), and the game inherits them from the launcher — which is why **Play** has always worked. The fix keeps that inheritance intact for the install relaunch, and writes the file list to a copy the launcher cannot delete before the game reads it. When the launcher was not started by the EA app there is no session to inherit, so the game is relaunched through LaunchServices instead, which at least starts it.

    Because the session comes from the EA app, **start the launcher from the EA app when you want to install a `.Sims3Pack`**. Started from the Finder it has no session to pass on, and the game will refuse the install.
  - *Warnings shown as raw keys,* such as `Sims3Launcher/Strings/kWarn_VerifyEPDependenciesFail:Text`. Twenty-three strings were never shipped in the Mac `Localizable.strings`: the two dependency warnings and every "requires this pack" line. The fix supplies them in English and French, so a pack with missing dependencies now explains that an expansion or stuff pack is missing and that the content is installed anyway.
  - *"Show file" buttons do nothing.* `NSWorkspace selectFile:inFileViewerRootedAtPath:` reveals a file through an Apple event to the Finder, which fails silently without Automation permission. The fix uses `activateFileViewerSelectingURLs:` instead, and falls back to opening the current tab's folder (`Downloads`, `Exports`, `Library`) when the launcher cannot resolve the file's path.
  - *Crash on quit.* The launcher's `UpdateBusinessLogic:` timer keeps firing during `[NSApplication terminate:]`, after its C++ host has been torn down. The timer is stopped as soon as quitting starts.

  The fix contains no hard-coded addresses and no assumptions about paths: everything goes through the Objective-C runtime and dyld interposing, and the launcher and game are located from the bundle you select. It therefore works on any Mac and with the game installed anywhere, whatever the launcher's language. The launcher's original binary and code signature are backed up and restored by **Revert all**. Applying it re-signs `Sims3Launcher.app` ad hoc, which drops EA's keychain access group; the Exchange services that used it have been shut down for years. What the fix did is logged to `~/Library/Logs/TS3LauncherFix.log`.

## Build

On macOS with the Command Line Tools installed, run `./scripts/build.sh`. The script builds a universal app, packages the supplied resources, signs it ad hoc and creates `dist/TS3 Mac Fixer.dmg`. The script also compiles the native libraries injected into the game (`assets/libts3fix.dylib`, from `dylib/`) and into the launcher (`assets/libts3launcherfix.dylib`, from `dylib-launcher/`), both x86_64 because the game and the launcher run under Rosetta. Signing is ad hoc and the app is not notarized by this build script.

This project is not affiliated with Electronic Arts. The Sims is a trademark of Electronic Arts.

## License

The project's original source code is licensed under the [MIT License](LICENSE), copyright © 2026 VHSmodding. Retain the copyright and license notice when redistributing it. Third-party code and bundled assets are subject to their respective authors' terms; the project license does not override them. Fishhook is distributed under its own [MIT license](dylib/FISHHOOK-LICENSE.txt).
