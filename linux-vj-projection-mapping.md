# Resolume Arena alternatives & projection mapping on Linux

*Chat summary — November 10, 2026*

---

## 1. Anything similar to Resolume Arena for Linux?

Resolume doesn't make a Linux version, and the Linux apps that come close each cover only part of what Arena does. Which one fits depends on whether you mostly launch clips live or do projection mapping.

### Closest to Resolume's live clip mixing

- **vimix**: The easiest switch for clip-and-layer VJing. It mixes and blends several movie clips and computer-generated graphics, with image effects, in real time. It reads almost all video codecs (many with hardware acceleration) and supports OSC remote control and live screen recording. It's free, open source and actively maintained. You can install it as a Flatpak, a Snap, or with `sudo apt install vimix`.
- **Showout**: A newer app built for Linux that looks a lot like Resolume. You load clips into scenes, mix four layers with a crossfader and effects, and fit the output with corner-pin or mesh warp. It also has MIDI mapping, tempo and transport sync over OSC, and saved shows. I couldn't find much about how mature it is, so test it before relying on it.

### The most capable option

- **ossia score**: Free and open source, and much more powerful, but it works differently. It's a timeline and scene sequencer, not a grid of clips. It started out as show-control and music software, but recent versions have focused on a real-time pipeline for live visuals. You can control OSC, MIDI, DMX, sound and video, and write ISF shaders, JavaScript, Faust or Pure Data. On Linux it can decode video on the GPU through VAAPI, CUDA or QuickSync. Version 3.9.0 added a full 3D pipeline plus new video capture, streaming and tracking devices. Expect a learning curve.

### For Arena's mapping and projector blending

- **Splash**: Handles multi-projector setups. You give it a 3D model of the surface, and it calibrates the projectors, blends them, corrects color, and feeds them video. It has been tested with a 6144×6144 video at 30Hz across 8 outputs. It's on Flathub, though the Flatpak version can't use JACK. It only does mapping and leaves content creation to other software, so you'd pair it with vimix or ossia.

### Older or niche options

- **LiVES** combines a video editor with a VJ tool, but users say its workflow isn't built around launching clips the way Resolume is.
- **Veejay** is a Linux classic, but its last stable release was 1.5.47 in February 2015.
- **Le Biniou** makes music-reactive visuals with layered effects, automatic sequences and live video mixing.

### Running Resolume itself on Linux

One user on the Resolume forum reports Arena mostly works in Bottles (a Wine front end), with small bugs like a menu not showing near the screen edge and a display glitch in the preview area. That's fine for prepping or testing, but I wouldn't trust it for a gig.

**My pick:** for club-style VJ sets, start with vimix and try Showout. For installations or mapping shows, use ossia score, with Splash if you have several projectors.

### Sources

- [vimix on GitHub](https://github.com/brunoherbelin/vimix)
- [vimix on Flathub](https://flathub.org/hu/apps/io.github.brunoherbelin.Vimix)
- [vimix repository mirror (install options)](https://git.terata.org/eessppeelllloo/vimix)
- [Showout on AlternativeTo](https://alternativeto.net/software/showout/about/)
- [FLOSS real-time visuals for media arts with ossia score (LGM 2026)](https://app.media.ccc.de/v/lgm-2026-110666-floss-real-time-visuals-for-media-arts-with-ossia-score)
- [ossia score v3.9.0 release](https://newreleases.io/project/github/ossia/score/release/v3.9.0)
- [ossia score: protocols and formats](https://ossia.io/score-docs/reference/protocols-and-formats.html)
- [Splash features (projection-mapping.org)](https://projection-mapping.org/?p=2467)
- [Splash overview (projection-mapping.org)](https://projection-mapping.org/splash/)
- [Splash repository mirror (Flatpak notes)](https://git.terata.org/eessppeelllloo/splash/src/commit/2ae35fece65709bfa2dbde798a2840840ede88ef)
- [Linux Audio Users list: VJ software alternatives](https://lists.linuxaudio.org/archives/linux-audio-user/2014-July/098063.html)
- [Veejay (Wikipedia mirror)](https://bafybeiemxf5abjwjbikoz4mc3a3dla6ual3jsgpdr4cjr3oz3evfyavhwq.ipfs.4everland.io/wiki/Veejay_(software).html)
- [Le Biniou (LinuxLinks)](https://www.linuxlinks.com/tag/vjing/)
- [Resolume forum: Linux support thread](https://resolume.com/forum/viewtopic.php?p=106671)

---

## 2. Looking for high quality projection mapping mainly

For high-quality mapping on Linux, I'd build around Splash, which is free. ossia score is a good second choice for multi-projector setups on flat surfaces. The best camera-based auto-calibration tools only calibrate on Windows, but you can still play back the result on Linux.

### Splash: the main pick

- **How it works:** It works from a 3D model of your surface. You make a model of the projection surface with UV mapping, and Splash calibrates the projectors (lens and position), blends them and corrects color. That's the right approach for buildings, objects and domes.
- **Performance:** In the developers' tests it handled a 4096×4096 video at 60Hz sent to eight outputs on two graphics cards, using the HapQ codec. Encode your content in HAP.
- **Still developed:** Version 0.12.0 came out on March 10, 2026, with a reworked interface. NDI input is now built in, but not in the Flatpak version because of licensing. To get NDI, install it another way.
- **Blender:** An included Blender add-on exports draft setups and updates the meshes live.
- **Limitation:** Calibration means lining up points on the model with where they land on the real surface by hand. It's not automatic camera calibration.
- **Feeding it video:** Splash only does the mapping. vimix can stream its output live over SRT or Shmdata, so vimix → Shmdata → Splash gives you a setup that runs entirely on Linux.

### ossia score: for flat or 2D multi-projector work

- Version 3.8.1 added an output mode that spreads across several windows for multi-projector mapping, with soft-edge blending and warping. It also plays DXV with hardware decoding, so your existing Resolume clips should play.
- Its docs still describe the mapping object as a simple 4-point corner pin without soft edges. The newer multi-window output is where the real mapping features are.

### Top tier: automatic camera calibration

VIOSO and Scalable Display are the tools professional installers use.

- VIOSO only runs on Windows 10 and 11, but its WarpBlend API has Linux instructions.
- Scalable's SDK works with OpenGL and DirectX apps on Windows and Linux. However, the SDK only reads calibration files; you need Scalable Display Manager to create them.
- **Getting around the Windows requirement:** The same calibration file can drive an NVIDIA graphics driver, a warping box, or a projector with built-in warping. That way your Linux machine just sends clean pixels.
- **NVIDIA caveat:** NVIDIA's warp and blend works on Linux, but according to one user on NVIDIA's forum, NVIDIA stopped supporting it on GeForce cards from driver versions 570 and 580. That means a workstation card, or staying on an older driver.

### Not available on Linux

MadMapper 6, the closest match to Arena's mapping features, is macOS and Windows only.

### Sources

- [Splash README (3D model calibration)](https://github.com/wukongxuetang/splash)
- [Splash repository mirror (performance figures)](https://git.terata.org/eessppeelllloo/splash/src/commit/694c17c06b08c05f05fd9d6ba77bbab08d447180)
- [Splash release 0.12.0 (Open Collective)](https://opencollective.com/splash/updates/release-0-12-0-and-more-improvements-to-the-user-interface)
- [Splash updated to version 0.11.4 (Open Collective)](https://opencollective.com/splash/updates/splash-updated-to-version-0-11-4)
- [Splash technical information (Blender add-on)](https://github.com/paperManu/splash/wiki/Technical_Information)
- [vimix streaming (repository mirror)](https://git.terata.org/eessppeelllloo/vimix/src/tag/0.8.2c)
- [ossia score v3.8.1 release](https://newreleases.io/project/github/ossia/score/release/v3.8.1)
- [ossia score docs: video mixing and mapping](https://ossia.io/score-docs/common-practices/11-video-mixing-and-mapping.html)
- [VIOSO 7](https://static.vioso.com/calibration-software/vioso7/)
- [VIOSO helpdesk (WarpBlend API on Linux)](https://helpdesk.vioso.com/documentation/integrate-3d-engines/unreal)
- [Scalable SDK](https://sdt-web-eleventy.pages.dev/products/scalable-sdk/)
- [Scalable Display FAQ](https://www.scalabledisplay.com/company/faqs)
- [NVIDIA forum: RTX Warp and Blend API](https://forums.developer.nvidia.com/t/rtx-warp-and-blend-api/249199)
- [MadMapper guide 2026](https://videomapping.store/?p=27036)

---

## 3. Setup: 3D objects and walls with multiple blended projectors

Splash fits this setup well. It treats a wall as a flat 3D model and an object as a more detailed one, and it handles multiple inputs mapped onto multiple 3D models, and has been tested with up to eight outputs on two graphics cards. The software isn't the hard part of a show like this. Quality depends mostly on your 3D models and your projectors.

### The workflow (all on Linux)

1. **Model the space.**
   - For walls, measure them and build simple boxes in Blender.
   - For objects, scan them with Meshroom, a free photogrammetry app that runs on Linux and Windows. Then clean up and UV-unwrap the scans in Blender.
   - Splash also needs a simple low-detail copy for calibration. Each projector has to see at least seven of its corner points, so place projectors where they can each see enough sharp corners and edges.
2. **Make the content.**
   - Pre-rendered: render from Blender using the same UV layout and export as HAP files.
   - Live: send video from vimix or ossia into Splash over Shmdata or NDI.
3. **Calibrate in Splash.**
   - Blender can export a draft Splash configuration to start from.
   - For each projector, you click a point on the model, then move the projected crosshair to where that point really is on the object. Splash adjusts a virtual camera to match the real projector. Running the calibration again or adding more point pairs improves the fit.
   - Once every projector is calibrated, a single shortcut (Ctrl+B) computes the blending automatically.
   - Color matching across projectors is automatic if you connect a camera that gPhoto supports.

### Hardware choices that matter most

- **Projectors:** Use the same model, with the same throw ratio and lens. Even identical units differ slightly in color, which the camera calibration fixes.
- **Overlap:** Plan for about 15–25% of the image width where neighboring projectors overlap.
- **Black level:** This is your biggest quality risk. Projectors can't show true black, so in an overlap both projectors' leftover light adds up. The result is a grey band on dark content. I couldn't confirm that Splash corrects for this. Choose projectors with high native contrast, and design content so the overlaps aren't pure black.
- **GPU:** Splash needs OpenGL 4.3 or newer for blending. NVIDIA is the safer choice on Linux. If you can, drive all projectors from one card, because outputs on separate cards are harder to keep in sync.
- **Mounting:** Mount projectors rigidly. Any bump means recalibrating.

### If Splash isn't precise enough

The next step up is automatic camera calibration with VIOSO or Scalable. Their calibration software only runs on Windows, and I couldn't find a way for Splash to load their calibration files. Switching would mean a different playback setup, so only do it once you need it.

### Start small

Begin with two projectors and one object against a wall corner. That tests scanning, UV mapping, calibration and blending before you buy more projectors.

### Sources

- [Splash README (multiple inputs and models)](https://github.com/jing-interactive/splash/blob/master/README.md)
- [Meshroom 2025.1.0 (MPC)](https://www.mpcvfx.com/en/news/mpc-celebrates-the-release-of-meshroom-2025-1-0/)
- [Splash walkthrough (calibration points, blending)](https://git.terata.org/eessppeelllloo/splash/src/commit/2ebf669b473b3e8908ab418a536750035aaa7683/docs/Walkthrough.md)
- [Splash user interface docs (calibration, OpenGL requirement)](https://git.terata.org/eessppeelllloo/splash/raw/commit/2ebf669b473b3e8908ab418a536750035aaa7683/docs/User_Interface.md)
- [Splash README (gPhoto color calibration)](https://github.imc.re/guozanhua/splash)
- [BenQ: How to make a great seamless edge blending](https://www.benq.com/en-ap/business/resource/trends/how-to-make-a-great-seamless-edge-blending.html)
- [Scalable Display: blending software (overlap and black level)](https://www.scalabledisplay.com/blending-software/)
