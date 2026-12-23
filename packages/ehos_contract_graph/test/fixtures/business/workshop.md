<!-- part 75005190ee677930: domain Workshop.Domain, 1 of 1, 0 rules, 0 words, 897 bytes -->
# Overview

The business of this application as a whole: its contexts and processes, who acts in it, and the systems it depends on.

## Contexts

- **Repairs**, in the core subdomain Bicycle repairs
- **Parts**, in the supporting subdomain Spare parts

## Processes

- **A repair, from booking to collection**: How a bike goes through the workshop.
- **A warranty claim**

## Who acts

- **Mechanic**, a person
  - Answers for: Repairs bikes safely
- **Customer**, a person
- **Payment gateway**, a system, standing for Card payments

## External systems

- **Card payments**, the application calls it
  - When it is down: a card cannot be charged
  - It usually answers within 2 seconds.
  - What it is asked: Charge a card; refund card

## How the contexts relate

- Parts supplies Repairs

## Whose personal data it keeps

- **Customer**

## Values

- **Priority**, one of: Same day, This week

<!-- part 4f4a51a738289805: context context:Workshop.Domain:repairs, 1 of 2, 5 rules, 1 words, 2996 bytes -->
# Repairs

A context of the application, in its core subdomain Bicycle repairs.

## What it is for

Takes a bike in, repairs it, and hands it back.

## Words

- **Job**: A bike taken in for a repair
  - Not to be called: Ticket (a ticket is the customer's receipt)
  - In pl: **Zlecenie**: Rower przyjęty do naprawy

## Values

- **Repair time**, in minutes
  - Rule: A repair time is more than zero minutes

## Job

### States

- **Booked**
- **In repair**
- **Done**, final
- Starts as **Booked** when Job booked
- From **Booked** to **In repair** when Repair started
- From **In repair** to **Done** when Bike returned

### Rules

- A job is booked once
  - Refuses: Book a bike in, Start the repair.
- A mechanic is assigned
  - Refuses: Start the repair.

### Decisions

- **Book a bike in**: Takes a bike in for a repair
  - Decided by: Customer, only the one the Job names.
  - Records: Job booked.
  - Examples: a customer books a bike in; a job is not booked twice
- **Start the repair**
  - Decided by: Mechanic.
  - Only while: Booked.
  - Records: Repair started.
  - Examples: a mechanic starts the repair
- **Hand the bike back**
  - Decided by: Mechanic.
  - Done automatically: when Payment taken (Return the bike once it is paid); when Collection deadline rings, during a run (Collection chase).
  - Only while: In repair.
  - Records: Bike returned.
- **remind customer**
  - Done automatically: when Repair started, during a run (Collection chase); when Reminder rings, during a run (Collection chase).

### Recorded facts

- **Note added**: What the mechanic saw on the bike
  - Recorded by: Mechanic.
  - Examples: a mechanic notes a worn chain

## Quote

### States

- **Draft**
- **Accepted**
- Starts as **Draft** when Quote drafted
- From **Draft** to **Accepted** when Quote accepted

### Rules

- A quote is accepted once
  - Refuses: Accept the quote.

### Decisions

- **Draft a quote**
  - Decided by: Mechanic.
  - Records: Quote drafted.
- **Accept the quote**
  - Decided by: Customer.
  - Only while: Draft.
  - Records: Quote accepted.

### Recorded facts

- **Payment taken**
  - Recorded by: Payment gateway.

## What happens by itself

- **Return the bike once it is paid**: when Payment taken, it issues Hand the bike back
  - Examples: a taken payment hands the bike back
- **Charge a deposit**: when Job booked, it asks Card payments: Charge a card
- **Say thanks**: when Bike returned

### Collection chase

- A run starts when Job booked and ends when Bike returned
  - Rule: A run chases one job
  - Examples: a booked job is chased after two days
- When Job booked, as a run starts: it sets Reminder
- When Repair started, during a run: it issues remind customer; it sets Collection deadline
- When Reminder rings, during a run: it issues remind customer
- When Bike returned, during a run: it cancels Reminder
- **Reminder** rings after 2 days, then remind customer
- **Collection deadline** rings at a moment the run holds, then Hand the bike back

<!-- part 9ce8c95faa955719: context context:Workshop.Domain:repairs, 2 of 2, 2 rules, 0 words, 524 bytes -->
# Repairs

A context of the application, in its core subdomain Bicycle repairs.

## Questions it answers

- **Open jobs**: The bikes in the workshop now
  - Asked by: Mechanic.
  - Rule: Only bikes not yet returned
  - Examples: open jobs list the bikes not yet returned

## Calculations

### Repair time

- **Estimate a repair**
  - Rule: Every repair takes at least 15 minutes

## Words used here

These words are defined in another part of this description.

- **Job**
  - In pl: **Zlecenie**: Rower przyjęty do naprawy

<!-- part 587d8a8d7990aa79: context context:Workshop.Domain:parts, 1 of 1, 0 rules, 1 words, 678 bytes -->
# Parts

A context of the application, in its supporting subdomain Spare parts.

One of its contracts has no document here, so part of this context is not described.

## What it is for

Keeps the spare parts the workshop fits.

## Words

- **Spare part**: A part kept in stock to fit a bike

## Spare part

### States

- **Ordered**
- **In stock**
- Starts as **Ordered** when Part ordered
- From **Ordered** to **In stock** when Part received

### Decisions

- **Zamów z wysyłką**
  - Decided by: Mechanic.
  - Records: Part ordered.
  - Examples: a mechanic orders a chain
- **Receive a part**
  - Decided by: Mechanic.
  - Only while: Ordered.
  - Records: Part received.

<!-- part 8fa30708aebdc78e: process process:workshop.repair, 1 of 1, 1 rules, 0 words, 663 bytes -->
# A repair, from booking to collection

A process of the application, which runs across its contexts.

How a bike goes through the workshop.

Accountable: Mechanic.

A run should end within 7 days of its start, not yet confirmed by the owner.

## Stages

- Stage 1, **Intake**: Job booked (Repairs)
- Stage 2, **Repair**: Repair started (Repairs)
- Stage 3, **Collection**: Bike returned (Repairs), which ends the run

## Promises

- Once Job booked, then Bike returned, within 7 days (not yet confirmed by the owner)

## Words used here

These words are defined in another part of this description.

- **Job**
  - In pl: **Zlecenie**: Rower przyjęty do naprawy

<!-- part eb7ee12d6ba42dd2: process process:workshop.warranty, 1 of 1, 0 rules, 0 words, 132 bytes -->
# A warranty claim

A process of the application, which runs across its contexts.

It has no document here, so it is not described.
