# Library kiosk · Did I borrow the book if the printer jammed?

You scan an available book and tap **Borrow**. The library records the loan, then the receipt printer jams. What does the kiosk tell you, and what should you retry?

This fictional example includes its own baseline and decision record below. Both views start with the same borrower, book and printer fault. Read down the page. Solid arrows request work and dashed arrows return results.

## Before · Kiosk v1

The kiosk treats a printed receipt as the signal that checkout succeeded.

```mermaid
sequenceDiagram
    title Kiosk v1
    participant K as Kiosk
    participant L as Loans
    participant P as Printer
    K->>L: Borrow book
    L-->>K: Recorded loan 42
    K->>P: Print receipt for 42
    P-->>K: Jam
    K->>K: Show checkout failed
```

## Target · Decision D2

The library approves a change to the kiosk. The loan service and printer keep their existing roles.

```mermaid
sequenceDiagram
    title D2 · Approved design
    participant K as Kiosk
    participant L as Loans
    participant P as Printer
    K->>L: Borrow book
    L-->>K: Recorded loan 42
    K->>P: Print receipt for 42
    P-->>K: Jam
    K->>K: Show loan and jam
```

Under D2 the kiosk would use the loan record to confirm checkout, so the borrower could retry just the receipt.

## Baseline source · v1 pseudocode

```text
onBorrow(book):
    id = Loans.record(book)
    if Printer.print(id):
        show("Checked out", id)
    else:
        show("Checkout failed")
```

In this example, `record` returns an ID only after saving the loan. A jam makes `print` return false. The loan stays on file in either branch.

## Decision record · D2, approved for this example

| Responsibility | Baseline owner | Approved rule and owner |
| --- | --- | --- |
| Establish checkout | `Loans.record` saves loan 42. | D2.1 · Loans still owns the record. The kiosk must show the returned ID even if printing fails. |
| Explain a jam | `onBorrow` replaces the loan result with a failure message. | D2.2 · The kiosk must report the printer fault separately and offer **Reprint**. |
| Retry | `onBorrow` offers no separate retry. | D2.3 · During this session, **Reprint** may call only `Printer.print(42)` for this loan. |

D2 describes intended behavior. The example contains no implementation of D2 and leaves recovery after a kiosk restart open.
