<!-- part b12c642716eaa9c7: domain Workshop.Domain, 1 of 1, 0 rules, 167 bytes -->
# Overview — what changed

What changed in the application as a whole since the earlier description.

## Who acts

- Role changed: **Rider**
  - Was called Customer

<!-- part 4e7b9bfcd7088ec9: context context:Workshop.Domain:repairs, 1 of 1, 1 rules, 833 bytes -->
# Repairs — what changed

What changed in this context since the earlier description.

## Rules

- Rule reworded (Job): A job is booked only once — was: A job is booked once

## Decisions

- Decision changed (Job): **Book a bike in**
  - Decided by, now also: Rider
  - Decided by, no longer: Customer
  - Refused when it would break, now also: A job is booked only once
  - Refused when it would break, no longer: A job is booked once
- Decision changed (Job): **Start the repair**
  - Decided by, now also: Rider
  - Refused when it would break, now also: A job is booked only once
  - Refused when it would break, no longer: A job is booked once
- Decision changed (Quote): **Accept the quote**
  - Decided by, now also: Rider
  - Decided by, no longer: Customer

## States

- State changed (Job): **In repair**
  - Now final
