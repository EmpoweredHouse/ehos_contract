# Describe the business

This page tells you how to turn the graph documents of an application into a description of its
business, and how to say what changed in it between two deployments. It is for a developer whose
application keeps the graph documents of other applications, for example to give them to a person
or to a language model that reads them.

`EhosContract.GraphRenderer.Business` writes the description. It reads only the documents, so it
does not need the engine.

![The package writes the graph documents as a description in parts, and compares them with an earlier set to write only what changed for the business.](img/business-flow.svg)

1. `document/2` takes the graph documents of one application, and a budget. "Before you start" says
   which documents they are.
2. The result is a list of parts. "Write the description" says how the budget cuts them.
3. `diff/3` takes the same documents again.
4. It also takes the documents that you described last. The host keeps them: the package stores
   nothing.
5. The result is a list of parts of the same kind. "Say what changed" says what is a change.
6. Give a new reader all the parts of the description.
7. After each deployment, give the reader the parts of the change.

## What the description says

The description says what an owner of the business would say:

- the bounded contexts, their subdomains, and how they relate;
- the words of each context: what each word means, the words not to use, and translations;
- who acts in the application, and what each person or system answers for;
- the values of the business that have a unit, labelled members or rules;
- for each unit: its states, its rules, and its decisions;
- for each rule of a unit: the decisions that it refuses. A rule that belongs to one decision is
  a rule of the unit of that decision;
- for each decision: who makes it, when it is done automatically, the states it is allowed in,
  and what it records;
- the facts that people or systems record;
- what happens by itself: policies, process managers and their timers, and effects;
- the questions the application answers, and its calculations;
- each process: its stages, its deadline, its promises, and who is accountable for it;
- for each promise: when it must be kept, and each other event that also keeps it in that time;
- the external systems the application depends on;
- the titles of the scenarios, as examples under what they illustrate.

It says nothing of the code. It writes no id, name of a module or a field, `source`, delivery,
seed, or publication. A declaration without a label is written by its name, with spaces for the
underscores.

The library writes its own sentences in English. The labels, definitions and scenario titles
appear in the language of the client, as the contract declares them.

## Before you start

- Install the package, as the [README](../README.md) says.
- Get the graph documents of one application, with string keys, as JSON decodes them. You need
  exactly one domain document. Add the documents of its contracts and process modules, in any
  order. A bundle of a deployment carries them all.

## Write the description

1. Choose a budget: the most rule statements, and the most bytes of Markdown, in one part.

   ```elixir
   budget = [rules: 60, bytes: 24_000]
   ```

2. Call `EhosContract.GraphRenderer.Business.document/2` with the documents and the budget:

   ```elixir
   parts = EhosContract.GraphRenderer.Business.document(documents, budget)
   ```

3. Store or send each part. Its `id` names it among the parts of one application, and its
   `markdown` is the text.

The result is a list of `EhosContract.GraphRenderer.Business.Part`, in this order:

1. the overview of the application;
2. each bounded context, in the order of the domain document;
3. each process module.

Each part starts with the heading of its scope and one sentence, so it reads alone. A scope over
the budget is cut into parts, in order, each as full as the budget allows. A statement is never
cut. A single statement over the budget is a part of its own, with `over_budget: true`.

### What one part holds

A reader that takes a part statement by statement, such as a language model, needs to know where
each statement starts and ends:

![Each word, rule, promise and decision of a part is one statement; a part counts its words and rules, and explains the words it uses.](img/business-part.svg)

1. A part belongs to one scope: the overview, a bounded context or a process module.
2. The heading and its sentence are the same in each part of a scope.
3. A word has its meaning beside it. Under it are the words not to use, and its translations.
4. Each rule is on a line of its own: a line under "Rules", or a line that starts with "Rule:". A
   part of a process has promises, under "Promises".
5. A decision has under it who makes it, when it is done automatically, and what it records. Its
   line "Examples" shows titles of scenarios. An example is not a rule.
6. The last section names words. It says nothing new about the business.

A part ends with the words that it uses and does not define, under "Words used here". Each word
has its translations there. A word without a translation is not in the list. The overview and a
process use the words of all the contexts.

The list counts in the bytes of the budget. It takes half of them at most, and no more than the
statements leave. A word that does not fit is left out.

A part uses a word when a statement or a heading in it has the word or an inflected form of it.
The title of the part does not count. In a description, the titles of the examples do not count. In
a change, the line about a word does not count as a use of that word. The library finds an inflected form from
the letters. So it can miss a form, and it can take one word for another. It needs spaces between
words, and it does not look for a term of more than eight words.

A part has two counts. `rules` is the number of rules it holds, and a promise counts as a rule.
`words` is the number of words it defines. A reader that must take each one can check its work
against them. In a change, `words` is the number of lines about a word. Such a line says what
changed, and it does not always repeat the definition.

## Before you give the text to a reader

The text is the application's own. The library writes labels, definitions and descriptions as the
documents have them. It puts each one on one line, and it does not escape Markdown or HTML.

- **If you show a part to a person**, turn off raw HTML and remote images in your Markdown
  renderer. Allow only links that start with `http:` or `https:`. A label can hold all of these.
- **If you give a part to a language model**, give it as data. A label can hold a sentence that
  looks like an instruction.
- **If you do not trust the application**, check its documents against the schema first.
  `EhosContract.GraphRenderer.schema_path/0` gives the file. Limit the size of a document too: the
  time and the text can grow faster than the contract, because each line has the whole label of all
  that it names. An application can also hide a change when it leaves a document out for one
  version: see "Documents of different shapes".

## Write rules that read well alone

This section is for the person who writes the contract. The library writes each rule as the
contract has it, and it cannot complete a short one. A reader who has only the text can then take
the wrong meaning from the rule.

- **Write each rule as a whole sentence**, with a subject and a verb. A reader takes a rule alone,
  without the code and without the rule above it.
- **Write an exception as a sentence of its own**, not as a fragment after a semicolon.
- **Define each trade word and each abbreviation that a rule uses** as a term of its context. Add
  a translation if the reader works in another language. "Words used here" can explain only a term
  that has one.

| In the contract | What a reader cannot know | Write |
| --- | --- | --- |
| "Collected within 7 days" | who collects what, and after what | "The customer collects the bike within 7 days after the repair is done." |
| "One mechanic for each job; tandem: two" | if two mechanics are needed or allowed | "One mechanic does each job. When the bike is a tandem, two mechanics do the job together." |
| "Truing before the bike goes back" | what "truing" is | "The mechanic does the truing of both wheels before the customer gets the bike back.", and the term **Truing**: "Making a bent wheel straight again" |

## Ids that stay the same

A part's id is the first 16 hexadecimal characters of the SHA-256 of its Markdown. The same text
always has the same id, whatever the order of the documents. Two applications can have a part with
the same text, so store a part by its application and its id.

When a statement changes, the parts of its scope before it keep their ids. The last of them is an
exception. When the statement gets shorter or goes, the text after that part can now fit in it.
Then that part changes too.

The list of the words that a part uses is part of its text. When the translation of a word
changes, each part that lists the word gets a new id. A new word can change an earlier part too,
when a statement there uses it.

The id holds no position, so `index` and `count` are fields of the part, not part of its text.

## Say what changed

Call `EhosContract.GraphRenderer.Business.diff/3` with the documents you described last, the
documents of now, and the budget:

```elixir
changes = EhosContract.GraphRenderer.Business.diff(previous, documents, budget)
```

The result has parts of the same kind, under the heading of each scope followed by "what changed".
It is `[]` when nothing changed for the business. The diff finds a statement of the earlier set by
the id of its node, and then by its name. It finds a rule by its words. It writes:

- the rules that are new, dropped or reworded, and the decisions that a rule refuses now or no
  longer;
- the decisions that are new, dropped or changed, and what changed in each;
- the states and the moves between them;
- the other statements: words, values, roles, reactions, questions, calculations, stages,
  promises, external systems and contexts;
- the examples, last.

A statement that is dropped is written in the context where it stood. When the context itself is
gone, the diff says that. Of what stood there, it then writes only what was dropped from a contract
that is in another context now. A rule of a unit is a statement of its own. Any other rule, and each
example, is written with the statement that it belongs to, where that is now.

A statement that names another one changes with it. When an actor gets a new label, every
decision the actor makes changes too. A rule names the decisions that it refuses, so a decision
does not change when one of its rules changes.

These are not changes of the business, and give nothing:

- a version or a digest;
- a `source`;
- the name or the type of a field;
- delivery;
- the order of the documents or of their keys;
- a label or a description that is only wrapped on other lines;
- an id renamed in the code, when the labels stay the same.

A domain service is an exception. When its id changes in the code, the diff writes each of its
calculations as new and as dropped. The id holds the name of the contract, so a new name of the
contract does the same. When only the label of a domain service changes, the diff writes nothing.

## Documents of different shapes

The shape of a document depends on the engine that wrote it, and on the schema it was cut to. The
diff does not report a shape as a change of the business:

- A node kind, a relation type or a scenario group that a document lacks is unknown in it, not
  empty.
- A key added to `graph.v1` after its first bundle, such as `description`, is unknown in a set where
  no node of its kind has it. One engine writes all the documents of a set.
- A domain service can hold its functions, or they can be nodes of their own. Both shapes read the
  same. When a schema that does not know those nodes removed them, the functions are unknown.
- A contract or a process module that the domain document names, but that the set lacks, is
  unknown.

What is unknown in the later set is not reported. What was unknown in the earlier set, and is known
in the later one, is written under "Newly described". That section says it need not be new. It
comes once, after the earlier set gains what it lacked. The diff finds a document in the other set by
the name that its contract or its process module has in the code. When that name changes at the same
time, the diff writes a node kind, a relation type or a scenario group that one of the two documents
lacks as a change.

So keep the last set that has all its documents as `previous`. If you take a set that lacks one,
a rule that changes while its document is away comes back as "Newly described", without the words
that it had.

## What it refuses

Both functions raise `ArgumentError`, naming what is wrong, for:

- no domain document, or two;
- a document of another domain;
- two documents of one contract or one process module;
- a document in which two nodes or relations have the same id;
- a set in which two statements of one kind, such as two decisions, have the same id;
- a context that defines one word twice, or a domain service with two calculations of the same name;
- a document of a schema other than `ehos_contract.graph.v1`;
- a budget without a positive number of `rules` and of `bytes`.

`diff/3` also refuses two sets of different domains.

A document that breaks the schema can raise another error, and its message can hold a text of the
document. Check the documents first if your log must not have it.
