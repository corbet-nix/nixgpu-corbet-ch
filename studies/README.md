# Studies

Written investigations that motivate design decisions — comparisons, failed
approaches, upstream research. Cross-linked from experiments/ where a study
led to a runnable experiment.

- `arbitration-model.md` — the three sharing layers, why priority preemption is inert here, and the decision to keep admission REACTIVE (measured-VRAM watcher) rather than build VRAM-aware admission machinery. Read before proposing any GPU scheduler/admission change.
- `watcher-vs-ladder.md` — the open record of whether the conductor's live ladder covers everything `pressure-watcher` does: covered capabilities with evidence, the gaps and their owners. The module stays until every gap is closed or decided.
