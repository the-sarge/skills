# Portfolio engineering skills

These skills carry engineering practices across repositories whose products have different guarantees.

## Language

**Portfolio testing standard** — The common expectations for effective, trustworthy test evidence across repositories. They cover test design and value (naming the break, exercising real collaborators, independent expectations, case selection, and avoiding test theater) alongside evidence reliability (what a test must establish, how it can give a wrong verdict, and what evidence a failure preserves).

_Avoid_ universal test suite, shared test framework

**Testing contract** — A repository’s accepted statement of the conditions under which a test can draw a specific conclusion about its product. The product’s own guarantees determine which outcomes a test must allow.

_Avoid_ product specification, test recipe
