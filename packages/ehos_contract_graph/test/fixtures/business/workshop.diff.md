<!-- part b12c642716eaa9c7: domain Workshop.Domain, 1 of 1, 0 rules, 0 words, 167 bytes -->
# Overview — what changed

What changed in the application as a whole since the earlier description.

## Who acts

- Role changed: **Rider**
  - Was called Customer

<!-- part de85c345f04fbbc7: context context:Workshop.Domain:repairs, 1 of 1, 1 rules, 0 words, 710 bytes -->
# Repairs — what changed

What changed in this context since the earlier description.

## Rules

- Rule reworded (Job): A job is booked only once — was: A job is booked once

## Decisions

- Decision changed (Job): **Book a bike in**
  - Decided by, now also: Rider
  - Decided by, no longer: Customer
- Decision changed (Job): **Start the repair**
  - Decided by, now also: Rider
- Decision changed (Quote): **Accept the quote**
  - Decided by, now also: Rider
  - Decided by, no longer: Customer

## States

- State changed (Job): **In repair**
  - Now final

## Words used here

These words are defined in another part of this description.

- **Job**
  - In pl: **Zlecenie**: Rower przyjęty do naprawy
