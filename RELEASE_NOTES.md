## TS3 Mac Fixer 1.8.0

- Added **Silent instruments in jam sessions**, on by default, under **Gameplay and UI**. When several Sims play together, the 64-bit Mac game writes the list of instruments in one format and reads it in another: only the first instrument is understood, and with three or more players no sound starts at all. The list is now read correctly, so drums, bass, guitar and piano are all heard.
- Added **Fewer freezes in the simulation** (beta) under **Performance**. It speeds up the game's scripts and reduces freezes and stutters during play:
  - the game looked up script types in a table sorted by name only, although 4,955 of them share the name "Definition". They are now sorted by their address;
  - a script memory cleanup that ran 30 times per second on Mac without ever finishing is skipped. The full cleanup that actually frees memory is kept;
  - scripts start with more memory (up to 2 GB, at most one eighth of the Mac's memory), so full cleanups are less frequent. After a wait of more than two seconds, such as loading, the game cleans up straight away if there is enough to free;
  - a needless system call made each time a script starts is avoided.
- Added **Mac audio output at 96,000 Hz** under **Performance**. It switches the Mac's audio output to 96,000 Hz while you play, then restores your usual setting when you quit.
- **Light propagation** and **Steady frame pacing (120 Hz displays)** are no longer in beta. Both remain off by default.
- **In-game colours**: the app now says that **Edge Smoothing** must be on in the game's graphics options for the styles to show.

## TS3 Mac Fixer 1.7.0

- Added **Light propagation** (beta) under **Light and colours**. Lamp light can reach other floors through openings and illuminate walls above foundations. Indoor light halos are softer. Press **Control + Option + E** to toggle the effect in game.

- Added **Tips** after **Launcher**. It brings together personal advice on iCloud Drive, simler90’s Gameplay Core Mod and NRaas mods.

- Added an optional **Rock Climbing Wall** fix under **Gameplay and UI**. Sims can climb solo or train using animations from the installed Store object. Training improves Athletic skill and Fun. Two selectable young adult or older Sims from the same household can race on two free walls less than 10 units apart on the same level. All three activities build Athletic skill and count towards strength training. Race messages are available in French and English.
- Reduced scenery showing through Sims, sharpening halos and heavy contact shadows in **In-game colours**.
- Added German, Spanish, Italian, Portuguese, Dutch, Danish, Finnish, Norwegian Bokmål, Swedish, Polish, Czech, Hungarian, Greek and Russian to the app, spoken filter names and solo climbing and training actions.

## TS3 Mac Fixer 1.6.1

- Fixed: the app was shown in French on every Mac that was not set to English. It is now in French on a French Mac and in English everywhere else.
- New: **Steady frame pacing (120 Hz displays)** (beta), in **Screen**, replaces **Triple buffering**, which had no effect: the game already uses three drawables. On ProMotion and other displays above 75 Hz, a game running faster than 60 fps showed some frames for one refresh and others for two, which makes the picture stutter. Frames are now evenly spaced, at up to 60 fps on a 120 Hz display (72 fps on 144 Hz). No effect on 60 Hz displays, on macOS 11, or when the game runs below that rate. Off by default; if Triple buffering was on, it is turned on in its place.
- New style in **In-game colours** (beta, Apple Silicon only): **Soft glow**, a light halo around bright areas with natural colours. It comes after Sepia when you press **Control + Option + C**.
- **Anisotropic filtering** (beta) now only applies to world textures: the interface, full-screen effects and shadows are left untouched.
- Launcher: the arrow and the white frame in the left menu now move to **Packs** when that section is open, instead of staying on the previous one.

## TS3 Mac Fixer 1.6.0

- New: **Posters and ads on buildings**, on by default, in **Visual bugs**. The theatre's movie posters, the large billboards and the signs on community buildings show up again instead of a plain grey square. The game's models point to these pictures as in-game ads, which are never loaded on Mac. The app copies the 46 affected models from your own game, makes them point to the same 17 pictures as normal textures, and saves the result in `Mods/Overrides`. No EA file is included. **Revert all** removes it.
- A thank-you window now opens when the fixes have been applied, with a link to support the project on Ko-fi.
- New: **In-game colours** (beta, off by default, Apple Silicon Macs only), in **Light and colours**. Changes the look of the picture while you play, with six styles: **Original colours**, **HD** (sharper, more detailed picture with more depth), **Vivid**, **Cartoon**, **Black and white** and **Sepia**. In game, press **Control + Option + C** to switch to the next style; after Sepia it goes back to the original colours. The style's name is announced (in French on a French Mac, in English otherwise) and your choice is kept for your next sessions. The filter is drawn on the 3D scene only: the game's interface keeps its colours. Screenshots taken with the game's own camera do not show the style; use the Mac's screenshots (Command + Shift + 3 or 4) to keep it. **Revert all** removes it.

## TS3 Mac Fixer 1.5.4

- New: **Invisible ocean waves**, on by default. The animated waves placed along beaches show up again. On Metal, the particle draw mode that paints them onto the water surface draws nothing. Boat and mermaid wakes (Island Paradise) use the same draw mode and are fixed the same way. The app reads the effects table from your own game, switches the 113 affected particle emitters to the normal draw mode, and saves the result in `Mods/Overrides`. No EA file is included. **Revert all** removes it.
- Fixes are now grouped by what they do: **Screen**, **Visual bugs**, **Light and colours**, **Performance**, **Gameplay and UI** and **Launcher**. A small label next to each fix shows how it works (native library, mod, shader, game setting or launcher).
- **Red pools fix** is renamed **Red pools**.
- One app for every Mac: TS3 Mac Fixer now runs on macOS 11 Big Sur and later, so there is no separate Big Sur download any more.

## TS3 Mac Fixer 1.5.3

- New: **Red flashing lots fix**, on by default. Large red triangles no longer flash across the screen when zooming out on big lots or lots with many objects. Found by switching off the game's shaders in game one by one: a single per-object shader that only outputs red was drawing into the visible image. The fix skips that shader's draws only.
- Removed: **Pink flash fix**. That shader patch did not fix the flashes and disabled a normal object shader. Clicking **Apply** removes it automatically from existing installations.

## TS3 Mac Fixer 1.5.2

- **Bluish lighting and reflections** improved: even less blue in the sky light and the lots' baked lighting, and the light coming in through windows is about 20% brighter. If the fix is already installed, open the app and click **Apply**: the previous version is replaced automatically.
- The app now detects the shader fixes correctly when the lighting fix is installed.
- **Launcher repair** now opens game screenshots and exported Sims3Pack files in the right folders, and downloads Mac Exchange creations directly into the game’s Downloads folder. Reapply the launcher repair to update an existing installation.
- Fixed deleted downloads and uploads remaining visible in the launcher list until restart.

## TS3 Mac Fixer 1.5.1

- New launcher features (with **Launcher repair**):
  - **Enable SP and EP selection** option: an **Extensions** button in the launcher lists your expansion and stuff packs inside the launcher window; untick a pack to disable it (moved to `The Sims 3 Packs/DisabledExtensions`), tick it to bring it back. Turning it on also installs **Launcher repair**; **Revert all** puts every pack back.
  - **Support me** button below **Installed Content**.
  - New launcher home page with a weekly poll and community links, replacing the dead EA page.
  - The **Version** label is moved up so it no longer overlaps the buttons.
- Fixed: in the launcher, deleted downloads and uploads now disappear from the list right away.
- Fixed: the **Bluish lighting** fix could fail (red X) when applied again together with **Flickering frosted windows** and **Red pools fix**; the fixes are now applied in the right order and work together.
- Fixed: walls and indoor lighting still looked blue; the lots' baked lighting (light maps and light basis maps) is now neutralised too.
- The log opens when you click **Apply**, and ends with a green **Done** or a red **Failed** mark.
- Existing users: open the app and click **Apply** to update the launcher; macOS asks again for access to Documents the next time the launcher starts.

## TS3 Mac Fixer 1.5.0

- New: **Bluish lighting and reflections** fix, on by default. Removes the blue tint of the game's lighting, indoors and outdoors: reflections are neutral grey, and the sky ambient light and the lots' precomputed lighting (light maps) are brought back to a natural, slightly warm white. A cream wallpaper now looks cream instead of light blue. Requires **Flickering frosted windows** and **Red pools fix**; **Revert all** removes it.
- New interface for TS3 Mac Fixer, for better readability.

## TS3 Mac Fixer 1.4.2

- New: **Remove bloom (glow) effect**, off by default. Adds `RenderPostProcessEnabled false` to the *On* setting of `AdvancedRendering` in `GraphicsRules.sgr`. Lamps and headlights no longer glow, and the heat haze in Egypt disappears. **Revert all** removes the line.
- The **Buggy launcher** fix is renamed **Launcher repair** (FR: « Réparation du lanceur »).

## TS3 Mac Fixer 1.4.1

- New: **Buggy launcher** fix for The Sims 3 Launcher, which EA last built against macOS 10.14. It no longer crashes when you open Downloads, Uploads or Installed Content; **Install** and **Uninstall** install and remove `.Sims3Pack` files again; warnings are no longer shown as raw keys such as `Sims3Launcher/Strings/kWarn_VerifyEPDependenciesFail:Text` (23 strings EA never shipped on Mac are supplied in English and French); the **Show file** buttons reveal the file in the Finder; and the launcher no longer crashes on quit.
- To install a `.Sims3Pack`, start the launcher from the EA app. The game only accepts an install request when it inherits the EA session the EA app hands to the launcher.
- The fix uses no hard-coded addresses or paths, so it works on any Mac and wherever the game is installed. The launcher's original binary and signature are backed up, and **Revert all** puts them back.

## TS3 Mac Fixer 1.3.2

- New: **Buggy EA eyelashes** fix. Installs Slamyy's eyelash mesh terminator as a default replacement in `Mods/Overrides`, removing the broken EA eyelash meshes. Credit: [Slamyy](https://modthesims.info/m/10188588).
- **Recommended performance settings for Apple Silicon** now set `MemoryUsageLimit` in `Sims3.ini` to about 3.9 GB (4176855695) instead of 512 MB, matching the resource memory cache used by the graphics settings.

## TS3 Mac Fixer 1.3.1

- **Recommended graphics settings for Apple Silicon** now also raise the game's resource memory cache from 200 MB to about 3.9 GB (`MemCacheBudgetValue` in `GraphicsRules.sgr`). If the graphics settings are already applied, click **Apply** again to add it; **Revert all** restores the original value.

## TS3 Mac Fixer 1.3.0

- New: **Disappearing terrain paint** fix. Lot terrain paint no longer vanishes after each brush stroke. Erased or undone paint stays visible until the save is reloaded; the save itself is correct.
- Includes the recommended graphics and performance settings for Apple Silicon, the snowy-road wall fix and the frosted window flicker fix.

Download the DMG, drag the app to Applications, and right-click Open on first launch. The app is ad-hoc signed and is not notarized. If using Tiny UI Fix, install the ocean and insect fix before regenerating Tiny UI Fix.
