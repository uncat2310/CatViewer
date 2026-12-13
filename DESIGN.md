# CatViewer Design System (`DESIGN.md`)

Unified cross-platform visual language for **CatViewer** (Windows Desktop, Android, and iOS / iPadOS), combining CatViewer's Porcelain Light / pure OLED Dark palette with Apple Human Interface Guidelines (iOS & iPadOS).

---

## 1. Visual Thesis & Principles

- **Thesis**: Gallery artwork is the hero; interface chrome stays quiet, translucent, and out of the way.
- **Signature Element**: Crisp porcelain/OLED surfaces with hairline borders, semantic category dots, and floating translucent glass capsules in the immersive reader.
- **Restraint**: One brand accent color (Apple Blue) reserved strictly for primary actions, active navigation, and interactive links. Zero decorative gradients or card-inside-card nesting.
- **Platform Native (iOS & iPadOS)**:
  - Compact widths (iPhone, iPad Slide Over): Native bottom `TabView` (4 tabs: 浏览 / 书库 / 下载 / 设置) with `NavigationStack` per tab and native `.searchable`.
  - Regular widths (iPad portrait/landscape): iPadOS 18+ `.tabViewStyle(.sidebarAdaptable)` (top floating tab bar convertible to sidebar) with iPadOS 17 `NavigationSplitView` sidebar fallback; multi-column adaptive cover grids (`GridItem(.adaptive(minimum:))`), side-by-side detail header, and hardware keyboard shortcuts in the reader.

---

## 2. Semantic Color Tokens

> Never use raw hex colors inside Views. Always reference semantic tokens from `CatTheme`.

| Token | Light Mode (Porcelain) | Dark Mode (Pure OLED) | Role / Contrast |
| :--- | :--- | :--- | :--- |
| `canvas` | `#F7F7F9` | `#000000` | Primary app background |
| `surface` | `#FFFFFF` | `#141416` | Elevated card & grouped list rows |
| `surfaceSecondary` | `#F1F1F4` | `#1C1C1E` | Secondary pills, chips, tag surfaces |
| `surfaceTertiary` | `#EBEBEF` | `#2A2A2D` | Segmented tracks, progress tracks |
| `inkPrimary` | `#141416` | `#F5F5F7` | Primary text (> 14:1 contrast) |
| `inkSecondary` | `#63636A` | `#98989D` | Secondary metadata (> 5.0:1 contrast) |
| `accent` | `#0071E3` | `#389BFF` | Primary CTA, active tint, links |
| `accentSoft` | `#E8F3FF` | `#132C47` | Soft tinted badges & active chip fill |
| `success` | `#1D8348` | `#34C759` | Connected status, completed downloads |
| `successSoft` | `#E7F6EC` | `#153320` | Success badge surface |
| `warning` | `#B36800` | `#FFB340` | Partial auth / IP quota caution |
| `warningSoft` | `#FFF3DD` | `#3A2912` | Warning badge surface |
| `destructive` | `#D93025` | `#FF6961` | Errors, destructive actions |
| `destructiveSoft` | `#FCECEC` | `#4A1B19` | Error badge surface |
| `star` | `#E09F1F` | `#F5B731` | Gallery rating star |
| `hairline` | `#000000` @ 10% | `#FFFFFF` @ 14% | Subtle 0.5pt strokes & dividers |
| `badgeBackdrop` | `#111318` @ 76% | `#0A0A0C` @ 82% | High-contrast overlay pills on covers |
| `readerCanvas` | `#FFFFFF` | `#000000` | Paper white (Light) / OLED black (Dark) |

### Category & Cloud Favorite Palette (10 Semantic Slots)

- `Doujinshi`: `#E05A47` · `Manga`: `#E58B2B` · `Artist CG`: `#D9A326` · `Game CG`: `#3E9E56` · `Western`: `#68A63C`
- `Non-H`: `#2E99B0` · `Image Set`: `#3F7EE6` · `Cosplay`: `#8C5CE6` · `Asian Porn`: `#C95DA8` · `Misc`: `#7F8A9C`

---

## 3. Typography (SF Pro & Dynamic Type)

Use SwiftUI semantic text styles so Dynamic Type scales cleanly up to Accessibility sizes:

| Role | SwiftUI Style | Weight & Features |
| :--- | :--- | :--- |
| Screen Title | `.largeTitle` / `.navigationTitle` | Bold, system navigation bar |
| Section Header | `.headline` / `.title3` | Semibold |
| Gallery Title (Grid) | `.subheadline` | Semibold, max 2 lines |
| Gallery Title (Detail) | `.title3` | Bold, unlimited lines |
| Body & Comments | `.body` / `.callout` | Regular, selectable |
| Metadata & Counters | `.caption` / `.footnote` | Medium + `.monospacedDigit()` |
| Badges & Tags | `.caption2` / `.caption` | Medium, single line |

---

## 4. Spacing, Radii & Elevation

- **Spacing Scale**: `4`, `6`, `8`, `12`, `16`, `20`, `24` pt.
- **Corner Radii**:
  - Tag pill: `8 pt`
  - Cover thumbnail & controls: `12 pt`
  - Grouped cards & sheets: `14–16 pt`
  - Floating reader HUD capsules & pagination capsule: `Capsule()` / `18 pt`
- **Elevation Rule**: Choose **either** a `0.5 pt` hairline border **or** subtle translucent material (`.regularMaterial` / `.ultraThinMaterial`) — never stack heavy shadows and thick borders together.
- **Touch Targets**: All interactive controls enforce at least `44 × 44 pt` hit areas (HIG iOS/iPadOS standard).

---

## 5. Adaptive Layout Rules (iPhone & iPad)

| Width Class | Navigation | Catalog Grid | Gallery Detail | Reader |
| :--- | :--- | :--- | :--- | :--- |
| **Compact** (iPhone / Slide Over) | Bottom `TabView` (4 tabs) | 2-column cover grid (`min: 158pt`) or compact list | Vertical hero + 2-column actions + 3-column preview grid | Single page default, tap zones, pinch-zoom, webtoon scroll |
| **Regular** (iPad / Landscape) | `.sidebarAdaptable` Tab Bar / Sidebar | Adaptive 4–6 column grid (`min: 176pt`) or spacious list | Wide side-by-side hero (`160×224pt` cover) + 5–7 column preview grid | Supports RTL/LTR true double-page spreads, hardware keyboard (`←` `→` `Space` `H` `R` `Esc`), floating max-`660pt` HUD capsules |

---

## 6. Accessibility & Motion

- Respect `@Environment(\.accessibilityReduceMotion)` — disable spring/slide animations when enabled, keeping instant opacity/state transitions.
- Respect `@Environment(\.accessibilityReduceTransparency)` — fall back to opaque semantic `surface` fills when materials are reduced.
- Every icon-only button provides `.accessibilityLabel(...)`.
- Never convey status by color alone: pair dots/tints with explicit Chinese text labels and SF Symbols.
