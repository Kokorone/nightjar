# Nightjar touch controls on iOS

The 0.2.2 adapter ports Nightjar's **modern Android gamepad**, replacing the previous IPA's Apple `GCVirtualController` overlay. It uses the existing layout, input rules, artwork paths and design tokens. It does not introduce a new controller design.

| Original Nightjar source | iOS/shared adapter |
| --- | --- |
| `app/src/main/java/com/limelight/binding/input/pad/PadLayoutDefaults.java` | `protocol/policy/src/touch_pad.rs`: the same adaptive positions, sizes, minimum touch areas and tablet cap |
| `PadInput.java`, `PadStickHandler.java`, `binding/input/StickMath.java` | Shared `touch_pad` and existing `stick` policy: floating/fixed axes, deadzone, face chords, diagonals, double-tap stick clicks and independent contacts |
| `PadSkin70.java`, `PadPainter.java`, `PadPainterControls.java`, `PadGlyphs.java` | `ios/Nightjar/TouchSkin.m`: Core Graphics drawing with the upstream Obsidian Ruby material, bezels, recessed sticks, glyphs and press/release effects |
| `res/values/design_tokens.xml` (`nj_pad_skin_*`) | The same ARGB colors, rim/keyline weights and Ruby pressed colors |
| `PadLayoutCodec.java` | The v1/v2 text layout fields, including width/height, opacity, touch reach and glyph family |
| `ModernController.java`, `PadEditorPanel.java` | UIKit control views and an iOS editor adapter; standard layout state is kept per orientation, globally or per game |

The Figtree 600 font is copied unchanged from `protocol/desktop/assets/Figtree-600.ttf`; its OFL notice remains bundled. The implementation and corresponding source retain Nightjar's GPL-3.0 license.

## Playing

In the stream Control Center's Quick tab, choose **On-screen controls** to show/hide them. The default has two staggered sticks, the D-pad, ABXY, LB/RB/LT/RT, L3/R3, View/Menu/Home and touchpad click. Blank space between controls still reaches the stream's mouse/trackpad handler. A second thumb can hold another control without releasing the first.

Sticks float where the thumb lands by default. A short stick tap followed by another touch holds L3/R3; the separate L3/R3 buttons also work. Sliding between adjacent face buttons can hold their chord. Controls brighten Ruby immediately and ease back over the original 120 ms release interval.

Touch shares player 1 by default, merging its buttons/triggers/sticks with a physical pad without one source's release wiping out the other. Physical controllers hide touch by default; the layout options can keep it visible, or assign touch a separate player when Multiple controllers is enabled. Opening menus, editing, hiding, rotating or backgrounding releases touch input.

## Editing

Choose **Edit on-screen controls** from Quick. Drag a control to move it, pinch to resize it, or hold it for width, height, opacity, touch area, reset and hide options. **Controls…** selects/shows standard controls; **Layout…** offers Default/Minimal presets, Xbox/PlayStation/Nintendo glyphs, floating/fixed sticks, deadzone, global opacity, physical-pad visibility and player behavior.

**Done** saves; **Cancel** restores the previous layout and options. Layouts are separate for portrait and landscape. Choose Save only for this game to create an override, or Save for all games to return this game to the shared layout.

Export writes a `.nightjar-pad` text document to the share sheet. Import accepts standard PadLayout v1/v2 text up to 64 KiB, leaving the existing layout intact when validation fails. This is the modern controller's text codec, distinct from the other Android `TouchLayout` JSON format for game keyboard/mouse bindings.

This adapter does not yet include Android's complete Pad Studio: automatic cluster split/join reconstruction, Steam Controller trackpads/back/grip controls, pointer/WASD/custom key or touch-zone editing, and per-physical-controller layout selection remain unported. Supported split gamepad members from an imported layout can be moved/edited individually. Files with unsupported keyboard/mouse or Steam controls are rejected rather than silently replacing them with different bindings.

## Quit lifecycle fix

The PC can terminate its stream before the `/cancel` success response arrives. The previous iOS handler immediately called `stopThen`, which called `nj_cancel` and could abort that successful quit's still-pending HTTP request. The confirmation now marks quit as intentional and defers stream cleanup until the reply. Real host refusals/errors remain errors; the shared host protocol and its ownership/current-game checks are unchanged.

Tests exercise that termination-before-response sequence, independent input-source merging, the native ABI, default Android geometry, stick/face/D-pad rules and layout persistence. Simulator captures show the actual UIKit adapter over a blank stream surface; no fake PCs or games are included in the device IPA.
