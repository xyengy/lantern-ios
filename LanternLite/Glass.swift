import SwiftUI
import UIKit

// MARK: - Liquid Glass kit
// Translated from the Windows app's "Apple-style ergonomic refresh" + "Liquid-Glass-style"
// override layer in static/style.css (backdrop-filter blur/saturate, dark neutral glass tint,
// hairline borders, soft shadows and the pop / rise / drift keyframes).

let glassTint = Color(red: 34.0 / 255.0, green: 32.0 / 255.0, blue: 44.0 / 255.0)
let glassDark = Color(red: 34.0 / 255.0, green: 33.0 / 255.0, blue: 44.0 / 255.0)

/// "Interface â†’ Liquid Glass" option (default on). Off = flat tinted glass everywhere: no live
/// UIVisualEffectView re-sampling the drifting background / floating blobs every frame, which is
/// the biggest GPU cost on older phones and the smoothest option while scrolling.
func lanternLiquidGlassOn() -> Bool {
    !lanternUITestMode
}

/// Backdrop-blur material in the real app; solid dark glass under -lantern.uitest (live
/// UIVisualEffectView blur makes XCUITest event synthesis crawl on the CI simulator) or when the
/// Liquid Glass option is turned off.
func lanternMaterialStyle(liquidGlass: Bool = lanternLiquidGlassOn()) -> AnyShapeStyle {
    (liquidGlass && !lanternUITestMode) ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(glassDark)
}

/// Blurred material + dark tint + hairline border + soft drop shadow (PC `.panel`, `.modal-card`,
/// `.dialogue-box`, `.choice-btn` â€¦). Uses SwiftUI materials so it really blurs the scene behind.
struct GlassSurface: View {
    var liquidGlass: Bool = true
    var radius: CGFloat = 20
    var tint: Color = glassTint
    var tintOpacity: Double = 0.44
    var material: Material = .ultraThinMaterial
    var border: Color = Color.white.opacity(0.10)
    var shadowOpacity: Double = 0.24
    var shadowRadius: CGFloat = 18
    var shadowY: CGFloat = 8
    var topHighlight: Bool = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill((liquidGlass && !lanternUITestMode) ? AnyShapeStyle(material) : AnyShapeStyle(glassDark))
            shape.fill(tint.opacity(tintOpacity))
            if topHighlight {
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.075), Color.clear],
                                          startPoint: .top, endPoint: .center))
            }
        }
        .overlay(shape.strokeBorder(border, lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, x: 0, y: shadowY)
    }
}

/// Capsule version for pills, chips and the composer.
struct GlassCapsuleSurface: View {
    var liquidGlass: Bool = true
    var tint: Color = glassTint
    var tintOpacity: Double = 0.42
    var border: Color = Color.white.opacity(0.10)
    var shadowOpacity: Double = 0.22
    var shadowRadius: CGFloat = 12
    var shadowY: CGFloat = 5

    var body: some View {
        ZStack {
            Capsule().fill(lanternMaterialStyle(liquidGlass: liquidGlass))
            Capsule().fill(tint.opacity(tintOpacity))
        }
        .overlay(Capsule().strokeBorder(border, lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, x: 0, y: shadowY)
    }
}

/// PC `.dialogue-box`: dark gradient at the profile's box opacity over a 30 px-style blur,
/// 24 pt corners, deep shadow + 1 px inner top highlight.
struct DialogueGlassBackground: View {
    var liquidGlass: Bool = true
    var boxOpacity: Double = 0.78
    var body: some View {
        let op = min(0.95, max(0.15, boxOpacity))
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ZStack {
            shape.fill(lanternMaterialStyle(liquidGlass: liquidGlass))
            shape.fill(LinearGradient(
                colors: [Color(red: 30.0 / 255.0, green: 30.0 / 255.0, blue: 38.0 / 255.0).opacity(op * 0.82),
                         Color(red: 18.0 / 255.0, green: 18.0 / 255.0, blue: 24.0 / 255.0).opacity(op * 0.95)],
                startPoint: .top, endPoint: .bottom))
        }
        .overlay(shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        .overlay(shape.strokeBorder(
            LinearGradient(colors: [Color.white.opacity(0.09), Color.clear], startPoint: .top, endPoint: .center),
            lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(0.45), radius: 26, x: 0, y: 14)
    }
}

extension View {
    func glassSurface(radius: CGFloat = 20, tint: Color = glassTint, tintOpacity: Double = 0.44,
                      border: Color = Color.white.opacity(0.10), shadowOpacity: Double = 0.24,
                      shadowRadius: CGFloat = 18, shadowY: CGFloat = 8, topHighlight: Bool = false) -> some View {
        background(GlassSurface(radius: radius, tint: tint, tintOpacity: tintOpacity, border: border,
                                shadowOpacity: shadowOpacity, shadowRadius: shadowRadius, shadowY: shadowY,
                                topHighlight: topHighlight))
    }

    func glassCapsule(tint: Color = glassTint, tintOpacity: Double = 0.42,
                      border: Color = Color.white.opacity(0.10), shadowOpacity: Double = 0.22,
                      shadowRadius: CGFloat = 12, shadowY: CGFloat = 5) -> some View {
        background(GlassCapsuleSurface(tint: tint, tintOpacity: tintOpacity, border: border,
                                       shadowOpacity: shadowOpacity, shadowRadius: shadowRadius, shadowY: shadowY))
    }

    /// Circular glass icon button (PC `.icon-btn`, 38 pt, blur 18 saturate 160%).
    func glassCircle(size: CGFloat = 38, tint: Color = glassTint, tintOpacity: Double = 0.44,
                     border: Color = Color.white.opacity(0.10)) -> some View {
        frame(width: size, height: size)
            .background(GlassCircleFill(tint: tint, tintOpacity: tintOpacity, border: border))
    }

    /// PC `.quick-card` / `.char-card`: lighter white gradient card on the backdrop, no blur.
    func glassCard(radius: CGFloat = 22, shadowOpacity: Double = 0.24) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.085), Color.white.opacity(0.03)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.11), lineWidth: 1))
                .compositingGroup()
                .shadow(color: .black.opacity(shadowOpacity), radius: 14, x: 0, y: 8)
        )
    }

    /// PC `.field input` / `.switch-row`: subtle white fill + hairline.
    func glassField(radius: CGFloat = 12) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.13), lineWidth: 1))
        )
    }

    /// PC `.p-acc` / `.sp-section` / `.switch-row`: inner card on the glass panel.
    func innerCard(radius: CGFloat = 16, open: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(open ? 0.075 : 0.055))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(open ? 0.15 : 0.10), lineWidth: 1))
        )
    }

    /// PC `pop-in` / `check-in` / `sheet-up`: fade + rise + tiny scale with cubic-bezier(.2,.8,.2,1).
    func appearRise(delay: Double = 0.0, distance: CGFloat = 10, scale: CGFloat = 0.985) -> some View {
        modifier(AppearRiseModifier(delay: delay, distance: distance, scale: scale))
    }

    /// Replays a PC-style beat entrance (fade + slide + small scale) every time `token` changes.
    func beatEntrance(token: String, distance: CGFloat = 14, dx: CGFloat = 0,
                      scale: CGFloat = 0.97, delay: Double = 0,
                      anchor: UnitPoint = .bottom, fade: Bool = true) -> some View {
        modifier(BeatEntranceModifier(token: token, distance: distance, dx: dx, scale: scale,
                                      delay: delay, anchor: anchor, fade: fade))
    }
}

/// Soft glide for a new story beat/page on iOS. Keeps the curve gentle (no snappy pop) and can
/// skip opacity on views that contain a live blur material, which would otherwise flash grey.
struct BeatEntranceModifier: ViewModifier {
    var token: String
    var distance: CGFloat
    var dx: CGFloat
    var scale: CGFloat
    var delay: Double
    var anchor: UnitPoint
    var fade: Bool
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var curve: Animation {
        .timingCurve(0.25, 0.1, 0.25, 1.0, duration: 0.5).delay(delay)
    }

    func body(content: Content) -> some View {
        content
            .opacity(fade ? (shown ? 1 : 0) : 1)
            .offset(x: shown ? 0 : dx, y: shown ? 0 : distance)
            .scaleEffect(shown ? 1 : scale, anchor: anchor)
            .onAppear { play() }
            .onChange(of: token) { _, _ in replay() }
    }

    private func play() {
        guard !shown else { return }
        if reduceMotion { shown = true; return }
        DispatchQueue.main.async {
            withAnimation(curve) { shown = true }
        }
    }

    private func replay() {
        if reduceMotion { shown = true; return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { shown = false }
        DispatchQueue.main.async {
            withAnimation(curve) { shown = true }
        }
    }
}

/// Stage presence fade for the character sprite: slides/fades off stage while the player's own
/// line is shown and glides back in afterwards. Driven by its own `withAnimation` (in a fresh
/// transaction) so it still animates when the triggering state change runs inside
/// `withoutAnimation` (bubble pages / history steps).
struct StagePresenceModifier: ViewModifier {
    var hidden: Bool
    @State private var shown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var curve: Animation {
        .timingCurve(0.25, 0.1, 0.25, 1.0, duration: 0.35)
    }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 10)
            .scaleEffect(shown ? 1 : 0.985, anchor: .bottom)
            .onAppear { shown = !hidden }
            .onChange(of: hidden) { _, h in
                if reduceMotion { shown = !h; return }
                DispatchQueue.main.async {
                    withAnimation(curve) { shown = !h }
                }
            }
    }
}

/// Round glass fill for icon buttons; re-evaluates when the Liquid Glass option is toggled.
struct GlassCircleFill: View {
    var liquidGlass: Bool = true
    var tint: Color = glassTint
    var tintOpacity: Double = 0.44
    var border: Color = Color.white.opacity(0.10)
    var body: some View {
        ZStack {
            Circle().fill(lanternMaterialStyle(liquidGlass: liquidGlass))
            Circle().fill(tint.opacity(tintOpacity))
        }
        .overlay(Circle().strokeBorder(border, lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(0.22), radius: 8, x: 0, y: 4)
    }
}

/// Blur-free glass for scrolling content (start screen panels, pills, cards): static translucent
/// gradient + hairline + highlight + shadow. Same dark-glass look over the smooth backdrop, with
/// no live `UIVisualEffectView` re-sampling the animated blobs every frame while the list scrolls.
struct StaticGlassSurface: View {
    var radius: CGFloat = 20
    var tint: Color = glassTint
    var tintOpacity: Double = 0.44
    var border: Color = Color.white.opacity(0.10)
    var shadowOpacity: Double = 0.24
    var shadowRadius: CGFloat = 18
    var shadowY: CGFloat = 8
    var topHighlight: Bool = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(tint.opacity(min(0.72, max(0.22, tintOpacity * 0.85 + 0.08))))
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.065), Color.white.opacity(0.02)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            if topHighlight {
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.055), Color.clear],
                                          startPoint: .top, endPoint: .center))
            }
        }
        .overlay(shape.strokeBorder(border, lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, x: 0, y: shadowY)
    }
}

extension View {
    func staticGlass(radius: CGFloat = 20, tint: Color = glassTint, tintOpacity: Double = 0.44,
                     border: Color = Color.white.opacity(0.10), shadowOpacity: Double = 0.24,
                     shadowRadius: CGFloat = 18, shadowY: CGFloat = 8, topHighlight: Bool = true) -> some View {
        background(StaticGlassSurface(radius: radius, tint: tint, tintOpacity: tintOpacity, border: border,
                                      shadowOpacity: shadowOpacity, shadowRadius: shadowRadius, shadowY: shadowY,
                                      topHighlight: topHighlight))
    }

    func staticGlassCapsule(tint: Color = glassTint, tintOpacity: Double = 0.42,
                            border: Color = Color.white.opacity(0.10), shadowOpacity: Double = 0.22,
                            shadowRadius: CGFloat = 12, shadowY: CGFloat = 5) -> some View {
        background(
            ZStack {
                Capsule().fill(tint.opacity(min(0.7, max(0.2, tintOpacity * 0.8 + 0.08))))
                Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.09), Color.white.opacity(0.03)],
                                              startPoint: .top, endPoint: .bottom))
            }
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
            .compositingGroup()
            .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, x: 0, y: shadowY)
        )
    }

    func staticGlassCircle(size: CGFloat = 38, tint: Color = glassTint, tintOpacity: Double = 0.44,
                           border: Color = Color.white.opacity(0.10)) -> some View {
        frame(width: size, height: size)
            .background(
                ZStack {
                    Circle().fill(tint.opacity(min(0.7, max(0.2, tintOpacity * 0.8 + 0.08))))
                    Circle().fill(LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.03)],
                                                 startPoint: .top, endPoint: .bottom))
                }
                .overlay(Circle().strokeBorder(border, lineWidth: 1))
                .compositingGroup()
                .shadow(color: .black.opacity(0.22), radius: 8, x: 0, y: 4)
            )
    }
}

struct AppearRiseModifier: ViewModifier {
    var delay: Double
    var distance: CGFloat
    var scale: CGFloat
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : distance)
            .scaleEffect(shown ? 1 : scale)
            .onAppear {
                guard !shown else { return }
                if reduceMotion { shown = true; return }
                let fire = {
                    withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.3)) { shown = true }
                }
                if delay > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: fire)
                } else {
                    DispatchQueue.main.async(execute: fire)
                }
            }
    }
}

/// Press feedback for the bubble pager arrows: a bigger glassy circle eases in behind the
/// pressed arrow with a slow bouncy spring, lingers while held, then fades/shrinks gently on
/// release; the arrow itself lifts slightly and brightens. No layout animation, so the bubble
/// never resizes.
struct BrightPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 1.08 : 1)
            .brightness(configuration.isPressed ? 0.12 : 0)
            .animation(.spring(response: 0.55, dampingFraction: 0.68), value: configuration.isPressed)
            .background(
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.16 : 0))
                    .frame(width: 52, height: 52)
                    .overlay(
                        Circle().strokeBorder(Color.white.opacity(configuration.isPressed ? 0.20 : 0),
                                               lineWidth: 1.2)
                    )
                    .scaleEffect(configuration.isPressed ? 1 : 0.55)
                    .opacity(configuration.isPressed ? 1 : 0)
                    .animation(configuration.isPressed
                               ? .spring(response: 0.55, dampingFraction: 0.62)
                               : .easeOut(duration: 0.42),
                               value: configuration.isPressed)
            )
    }
}

/// Subtle press feedback for custom buttons (the touch stand-in for the PC's hover lift).
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

/// PC phone modal sheet: blurred dark material behind the cards (`rgba(30,30,36,.80)` + blur 50).
struct GlassSheetBackdrop: View {
    var liquidGlass: Bool = true
    var body: some View {
        ZStack {
            Rectangle().fill(lanternMaterialStyle(liquidGlass: liquidGlass))
            glassDark.opacity(0.68)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Present a sheet as a PC-style frosted glass sheet (clear system backing + drag grip).
    func glassSheet() -> some View {
        self
            .presentationBackground(.clear)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(30)
    }
}

// MARK: - Ambient motion (PC `.bg-img` drift + `.bg-blobs span` float)

/// Slow ~48 s alternate drift of the painted background (PC `@keyframes drift`).
/// Runs as a Core Animation transform (scale/offset only) on the render server â€” the old
/// `TimelineView(.animation)` re-evaluated the SwiftUI body 20Ã—/s, which made scrolling and every
/// other animation feel laggy on device.
struct DriftingImage: View {
    let image: UIImage
    let width: CGFloat
    let height: CGFloat
    var enabled: Bool = true
    /// Highlight bloom only (PC #lantern-bloom parity) while Weather & time look is on; base image stays untouched.
    var bloom: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    private var live: Bool { enabled && !reduceMotion && !lanternUITestMode }

    var body: some View {
        ZStack {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
            // No custom highlight layer here: SwiftUI's `.blendMode(.screen)` composites in linear
            // extended colour, which made the thresholded copy far stronger and warmer than the PC's
            // sRGB SVG #lantern-bloom (looked over-saturated / high contrast). The untouched base
            // image + PC `.bg-vignette` + PC time tint are what Windows effectively shows.
        }
        .compositingGroup()
        .frame(width: width, height: height)
        .scaleEffect(1.04 + 0.07 * (drift ? 1 : 0))
        .offset(x: width * (-0.006 + 0.012 * (drift ? 1 : 0)),
                y: height * (-0.004 + 0.009 * (drift ? 1 : 0)))
        .animation(live ? .easeInOut(duration: 24).repeatForever(autoreverses: true) : nil, value: drift)
        .frame(width: width, height: height)
        .clipped()
        .onAppear { if live { drift = true } }
        .onChange(of: live) { _, on in
            if on {
                drift = true
            } else {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { drift = false }
            }
        }
    }
}

/// Three slow floating colour glows behind the start screen / sheets (PC `.bg-blobs`).
/// Soft radial gradients animated by Core Animation transforms: no `TimelineView` body churn and
/// no full-screen live `.blur(radius: 60)` (the old version was a constant main-thread + GPU tax).
struct FloatingBlobs: View {
    var enabled: Bool = true
    var accent: Color = lanternAccent
    var g2: Color = Color(red: 0.23, green: 0.12, blue: 0.31)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var p1 = false
    @State private var p2 = false
    @State private var p3 = false

    private var live: Bool { enabled && !reduceMotion && !lanternUITestMode }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let big = max(w, h)
            ZStack {
                blob(color: g2, size: big * 0.62)
                    .position(x: w * 0.08, y: h * 0.10)
                    .offset(x: big * 0.06 * (p1 ? 1 : 0), y: big * 0.05 * (p1 ? 1 : 0))
                    .scaleEffect(p1 ? 1.12 : 1.0)
                    .animation(live ? .easeInOut(duration: 18).repeatForever(autoreverses: true) : nil, value: p1)
                blob(color: accent.opacity(0.7), size: big * 0.58)
                    .position(x: w * 0.95, y: h * 0.92)
                    .offset(x: -big * 0.07 * (p2 ? 1 : 0), y: -big * 0.05 * (p2 ? 1 : 0))
                    .scaleEffect(p2 ? 1.0 : 1.12)
                    .animation(live ? .easeInOut(duration: 21).repeatForever(autoreverses: true) : nil, value: p2)
                blob(color: Color(red: 0.37, green: 0.44, blue: 1.0).opacity(0.5), size: big * 0.42)
                    .position(x: w * 0.62, y: h * 0.42)
                    .offset(x: big * 0.05 * (p3 ? 1 : 0), y: -big * 0.05 * (p3 ? 1 : 0))
                    .scaleEffect(p3 ? 1.12 : 1.0)
                    .animation(live ? .easeInOut(duration: 24).repeatForever(autoreverses: true) : nil, value: p3)
            }
            .frame(width: w, height: h)
            // No `.blendMode(.screen)` here: a full-screen screen-blend of three huge animated
            // layers forced a full-screen offscreen composite every frame and made scrolling
            // choppy. Normal blending looks nearly the same over the dark backdrop and is far
            // cheaper on the GPU.
            .opacity(0.72)
            .onAppear {
                if live {
                    p1 = true
                    p2 = true
                    p3 = true
                }
            }
            .onChange(of: live) { _, on in
                if on {
                    p1 = true
                    p2 = true
                    p3 = true
                } else {
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) { p1 = false; p2 = false; p3 = false }
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private func blob(color: Color, size: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0.55), color.opacity(0.18), .clear],
                                 center: .center, startRadius: size * 0.05, endRadius: size * 0.5))
            .frame(width: size, height: size)
            // Rasterise each huge gradient once, then animate only the layer transform on the GPU.
            .drawingGroup()
    }
}

// MARK: - Swipe navigation (app pages, never inside a story)

/// Swipe right anywhere on a page to go back, swipe left to go forward. Quick horizontal
/// drags only, so vertical scrolling, taps and slow slider drags keep working.
private struct SwipeNavModifier: ViewModifier {
    var enabled: Bool = true
    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    @State private var started: Date?
    @State private var fired = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    if started == nil { started = Date() }
                    guard enabled, !fired, let start = started else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    // Fast flick: fire mid-swipe as soon as the finger clears ~26 pt, the way the
                    // system swipe feels. Slow drags wait for lift (so selecting text / sliders
                    // doesn't flip pages by accident).
                    guard abs(dx) >= 26, abs(dx) > abs(dy) * 1.5 else { return }
                    guard Date().timeIntervalSince(start) <= 0.4 else { return }
                    fired = true
                    if dx > 0 { onBack?() } else { onForward?() }
                }
                .onEnded { value in
                    let elapsed = started.map { Date().timeIntervalSince($0) } ?? 1
                    started = nil
                    let already = fired
                    fired = false
                    guard enabled, !already else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) >= 50, abs(dx) > abs(dy) * 1.6, elapsed <= 0.9 else { return }
                    if dx > 0 { onBack?() } else { onForward?() }
                }
        )
    }
}

extension View {
    func lanternSwipe(enabled: Bool = true, onBack: (() -> Void)? = nil, onForward: (() -> Void)? = nil) -> some View {
        modifier(SwipeNavModifier(enabled: enabled, onBack: onBack, onForward: onForward))
    }
}
