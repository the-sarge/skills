# Widgets

A widget is a small interactive model of one idea that the reader operates: they change something and watch the mechanism respond. Read this at the plan stage to choose widgets and at build to make them.

## Choosing widgets

Start from the tension chain (or the cruxes, on a disagreement page): for each link, ask what the reader would understand better by *doing* than by reading. That link gets a widget; the others stay prose. Each widget teaches exactly one idea, and the plan says which. A typical page has three to six. Choose the pattern by the kind of mechanism being taught:

| Pattern | Use when | The reader manipulates | Example |
| --- | --- | --- | --- |
| **Simulation** | Behavior emerges over time or from randomness | Parameters, then run or step | BBR's bandwidth probing cycle; a peeling decoder on random packets |
| **Manipulable structure** | A data structure keeps an invariant | The structure itself: insert, delete, tamper | Edit one Merkle leaf and watch the path to the root change |
| **Step-through sequence** | An exchange or algorithm unfolds in discrete steps | Next, back, auto-play | ICE candidate gathering and checks; CPace message flow; a toy decode |
| **Calculator / model** | A closed-form relationship | Sliders over the inputs, with the output plotted | Bond price against yield, for several maturities |
| **Architecture map** | A system of components and flows | Click a component to see its role and what flows through it | GridCast's services; a CI pipeline and its Task targets |
| **Timeline and map scrubber** | Events unfold in time and space | A time slider driving events and territory | The Civil War by month |
| **Causal web** | Several forces combine to produce an outcome | Select a factor to see its links and evidence, and who emphasizes it | Causes of the Reformation; Fed rate transmission channels |
| **Comparison table** | Alternatives trade off along shared dimensions | Sort, filter, or highlight a dimension | Erasure codes by overhead and speed |
| **Before/after toggle** | One change transforms a picture | A toggle | With and without a precode |
| **Crux map** (disagreement) | Positions follow from premises | Choose a stance on each crux and see which positions hold that combination | Positions on a constitutional question by stance on fixed meaning, precedent, and who should adapt the law |
| **Two readings** (disagreement) | One text, data set, or event is read differently | Toggle between each position's annotated reading | One constitutional clause read by each interpretive school |
| **Position spectrum** (disagreement) | Many positions spread along a few cruxes | Select a position to open its strongest statement | Schools of interpretation along fixed-versus-evolving meaning |

Crux maps, two readings, and position spectra show how positions follow from premises; they never score, rank, or recommend.

## Rules for every widget

- **Models the real mechanism.** A simulation runs the actual algorithm or formula on the reader's inputs; an animation of the expected result is not a model. Where it simplifies, its caption carries an honesty label naming the simplification.
- **Runs each rival at its best.** When one model runs several rival mechanisms or positions side by side (competing algorithms, schools' models), each runs as its own adherents would set it up for the scenario shown: the settings they would choose there rather than a default meant for another setting, the optional behaviours its specification permits, and only the information its real system has. Where the model cannot do that, the caption's honesty label names the handicap or the advantage.
- **One idea.** If a widget needs two captions to explain, it is two widgets.
- **Says what to try.** The caption gives one or two concrete things to do and what to notice ("Push the yield from 4% to 6% and watch the 30-year bond fall far more than the 2-year").
- **Has a reset** that returns it to its initial state.
- **Deterministic.** Randomness comes from `Explainer.seededRandom(seed)`, so a reset replays the same run and `verify/` scripts can reproduce it. Offer a "new seed" control when variety teaches something.
- **Keyboard operable.** Native `<button>`, `<input type="range">`, and `<select>` controls; visible focus; an `aria-label` on any control without visible text.
- **Respects reduced motion.** Check `Explainer.prefersReducedMotion()`; when true, jump to end states rather than animating.
- **Works at phone width.** Scale SVG with `viewBox`; stack controls; keep touch targets at least 40 px.
- **Uses a well-mixed hash.** When a widget hashes real inputs (words, keys), use a hash with good low-bit mixing, such as FNV-1a followed by MurmurHash3's `fmix32` finalizer, and look at where the worked example's inputs actually land before writing prose around them. Tiny tables expose weak hashes: plain FNV-1a modulo 16 can put every probe on an odd position.
- **Reads its numbers out.** Show the key values as text (`<output>`), not only as shapes, so the reader and the verify scripts can check them.

## Building inside the template

Each widget is a `<figure class="widget" id="w-<name>">` with the template's structure: `.widget-head` (a `.widget-label` such as "Interactive 03" and a `.widget-title`), `.widget-controls`, `.widget-stage`, and `figcaption.widget-caption`, plus a `<button data-reset>`. Register its behavior once, in the widget scripts block at the end of the body:

```js
Explainer.registerWidget("w-name", {
  init(root) { /* build the stage, wire controls, draw the initial state */ },
  reset(root) { /* restore the initial state, including the seeded random stream */ }
});
```

The template's sample coin-flip widget shows the full pattern, including seeded randomness and reduced motion; replace it. Draw with SVG for diagrams and structures that need crisp text and per-element interaction; use Canvas for many moving particles or dense plots. Colors come from the theme variables (`var(--accent)` and so on) so the widget matches the page's identity.

Put the widget's pure logic (the simulation step, the formula, the data structure) in plain functions separate from drawing, so the same logic can be copied into a `verify/` script and checked.
