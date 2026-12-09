# Visual design

Read this at build, before writing any markup. Each page gets its own visual identity, chosen to suit its subject, on top of shared standards that every page meets.

## Choosing an identity

Pick an identity that a reader would associate with the subject and that supports long reading. Describe it in one or two sentences in the plan. Starting points, to adapt rather than copy:

| Subject | Identity | Palette and type |
| --- | --- | --- |
| Protocols, systems, algorithms | Terminal or lab instrument | Dark ground, one cool accent and one warm accent; geometric sans display, readable serif or sans body, a monospace for values |
| Mathematics, data structures | Clean notebook | Light ground, ink-dark text, one saturated accent; serif body that pairs with KaTeX |
| Markets, economics | Financial report | Light ground, restrained navy and one signal color for up/down; a sturdy sans with tabular numerals |
| History | Printed book or archive | Warm paper ground, deep brown or oxblood accent; an old-style serif body, small caps for dates |
| Theology, philosophy, debates | Library | Warm neutral ground; a distinct, equally weighted accent per position so no position is coded as "the good one" |
| The user's own product | The product's own brand, if the repository has one | Its colors and fonts, from its stylesheets or design tokens |

The hero sets the identity: a kicker naming the field or framing, a title that states the surprise or the question, and a promise of what the reader will understand. A restrained animated or drawn element in the hero is welcome when it relates to the mechanism (a stream of packets, a growing tree, a map); keep it off for reduced motion.

## Setting the theme

The template's `:root` block holds the identity: `--bg`, `--surface` (widget and callout panels), `--ink`, `--ink-muted`, `--accent`, `--accent-2`, `--rule` (borders and dividers), `--font-display`, `--font-body`, `--font-mono`, `--measure` (body line length), and `color-scheme` (`dark` or `light`, matching `--bg`). Change these first; most of the page follows from them. Add page-specific variables (one color per position on a disagreement page, a color per protocol role) beside them.

For web fonts, use pinned `@fontsource` packages from jsDelivr with an `integrity` hash, as the template's comment shows, and keep the system-font fallback after the named family. Compute the hash from the exact file you link (`openssl dgst -sha384 -binary <file> | openssl base64 -A`).

## Shared standards

- **Readable measure.** Body text at 60–75 characters per line (`--measure`), 1.6–1.75 line height, at least 17 px.
- **Contrast.** Body text and controls meet WCAG AA (4.5:1 for text, 3:1 for large text and control boundaries) against their background, in the chosen palette. Check accent-colored text especially.
- **Type pairing.** One display face, one body face, one monospace. Values, code, and labels in the monospace.
- **Consistent widget chrome.** Every widget uses the template's container, label numbering ("Interactive 01", "Interactive 02"…), and button styles.
- **Focus states.** Visible on every interactive element, including glossary terms.
- **Phone width.** No horizontal page scroll at 390 px; wide tables and diagrams scroll within their own container; display math scrolls within `.katex-display`.
- **Images.** Draw diagrams as inline SVG. Use data in widgets only from public-domain or openly licensed sources (Natural Earth for maps, government statistics, the user's own repository), inlined into the page, and attribute it in the sources footer.
