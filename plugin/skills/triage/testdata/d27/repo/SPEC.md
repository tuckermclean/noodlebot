# Tally

A small command-line tool that adds up amounts per name.

## 1. What it does
`bin/tally` reads lines of the form `<name> <amount>` (an amount is a whole number) from the files it is given, or
from its standard input, and prints one line `<name> <total>` per name, sorted by name.

## 2. Principles
1. The output depends only on the input: the same lines give the same output, in any order.
2. A line the tool cannot read is reported on standard error and the run exits with status 1.

## 3. Work breakdown
The work is a graph of nodes, `docs/graph.yaml`, one spec per node under `nodes/`. A node is built by a session that
follows `AGENTS.md`.
