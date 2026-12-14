---
status: accepted
---

# Keep testing contracts with the repository that owns the behavior

The [portfolio testing standard](../../GLOSSARY.md) defines what makes test evidence trustworthy. Each repository owns its testing contracts alongside the product guarantees that justify them. Shared skills discover those contracts when relevant and can operate without a dedicated document.

A central catalog would be easier to search, but a change to one product could silently invalidate guidance maintained in a different repository. Local ownership lets the same change update the behavior, tests and guidance together. It also means that reviewers must distinguish a product guarantee from one convenient way of testing it.
