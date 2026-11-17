# Can the conductor's ladder replace `pressure-watcher`?

The record of one question, kept current until it is closed: does the live
ladder of the VM/GPU conductor (`cdct` decides; `cwld follow` observes and
executes, with `clnx` reading the Linux facts) cover everything the
`pressure-watcher` module does? The module is removed only when every row
below is covered, and until then it stays in this repository unchanged.

Read at cdct `26af7ed`, clnx `3793732`, cwld `83c8b63` and this repository's
`modules/conductor` on 2026-11-17. On the production host the watcher's
deployment was retired on 2026-11-16 in favour of the ladder. That is the
host's decision; it does not decide what this repository offers.

## Covered

| Watcher capability | Ladder | Evidence |
|---|---|---|
| Starved pod: a managed tenant not Ready for `graceTicks` while VRAM is above `hiWater` | `PodNotReady`: a tenant with `readyReplicas < replicas`, counted in consecutive observations, `grace_ticks` 2 | cwld `src/ladder.rs` (`Counters::observation`); cdct `src/gpu.rs` (`StarvationSignal::is_graced`) |
| The trigger must outrank the victim; never act without a lower-priority candidate; the lowest-priority running tenant leaves | The same gates in the same order; ties break on the tenant name | cdct `decide_ladder` (`NoLowerPriorityTenant`) |
| Scale the owning Deployment to 0 | A Deployment or StatefulSet to 0, with Argo CD's reconcile held for its namespace | clnx `src/backends/kube.rs` (`set_replicas`, `set_skip_reconcile`); shed proven on a real Deployment |
| Cooldown after a kill (3 ticks, about 18 s) | `cooldown_secs` 18, a deadline in time instead of a tick count | cdct `src/policy.rs` (`cooldown_until`) |
| `hiWater` 0.85, `gttDelta` 64 MiB, `graceTicks` 2, `desktopPriority` 2000000, `brokerPriority` 1000 | The same defaults, exposed as `nixgpu.conductor` policy options | cdct `GpuPolicy::default`; `modules/conductor/options.nix` (`vramFullFraction`, `gttDeltaBytes`, `graceTicks`, `cooldownSecs`, `desktopPriority`, `brokerPriority`) |
| Media-engine tenants are never a trigger or a victim (B3) | A workload that requests no compute is not a tenant; selected by the resource it requests instead of a label | clnx `src/pressure.rs` (`compute_tenants`) |
| Registration guard: a guarded resource at 0 or absent for 5 ticks, only while the plugin pod is Running; a failed node read is never zero; about 5 min cooldown after a bounce | The same: 5 observations, plugin Running, a failed read counts nothing, `guard_cooldown_secs` 300 | clnx `guard_zero`, `zero_resources`; cdct `decide_guard` |
| Broker poll fails open: an unreachable broker never fabricates starvation | `broker_stuck` is `None`, never a count | clnx `observe`, `stuck_models` |
| Refuses to guess its node | The node is configured, never guessed | cwld follow configuration (`ladder.node`) |
| The sole active arbiter (CONTRACT.md) | One arbiter for the card: the same conductor also decides the card's hand-over to virtual machines | cdct |
| (no restore: a scale-from-zero front refills on demand) | Restore: a shed tenant comes back once the VRAM its shed freed is free again, measured | cdct `src/ladder.rs` (`measure_freed`, `decide_restore`); restore proven on a real Deployment |
| Observability: log lines only; no metrics and no alerts | Conductor events `gpu.tenant_shed` and `gpu.device_plugin_restart` on `cdct watch`; no metrics either | cdct `src/daemon.rs` |

## Gaps

| # | Gap | Watcher | Ladder today | Owner |
|---|---|---|---|---|
| 1 | Desktop GTT spill | Polled every 6 s, so a heavy game sheds within about 12 s | Closed and proven live on 2026-11-17 (clnx `2390f1c`, cwld `81cf591`, nixvm `cbd72d6`): clnx's card sampler reads the two counters every 6 s and wakes the observer only while the full card spills, when a spill ends and when VRAM crosses the full fraction. Proof below | closed |
| 2 | Registration-guard latency | 5 ticks, about 30 s | 5 observations; with idle tenants the Node object changes about every 5 minutes (the kubelet's status report), so up to about 25 minutes; never proven live | code (cdct/clnx/cwld) |
| 3 | Broker starvation | Polls `/running` every tick | Reads `/running` at each event, woken by the broker's `modelStatus` events; the follow service had no `curl` on its path until nixvm `4a9b992`; never proven with a really stuck model | lands with the next cwld deployment |
| 4 | Tenant scope | Any managed pod, any PriorityClass by its numeric value; a pod without a Deployment is deleted | Only Deployments and StatefulSets whose class is one of `gpu-desktop`, `gpu-interactive`, `gpu-besteffort`; extra classes from `priority-ladder`'s `classes`, and changed class values, are not seen | code |
| 5 | Node scope | A per-node DaemonSet, pods filtered by `spec.nodeName` | Workloads are listed cluster-wide; on a multi-node GPU cluster a tenant on another node could be shed | code |
| 6 | Re-grace after a shed | All grace counters reset after a kill | In code 2026-11-17 (cwld `645594f`, nixvm `cc6f604`): after a shed the observation counters clear and the card sampler's running spill count becomes the new base, so every signal earns its grace again; deploy pending | code |
| 7 | Knobs | `guardGraceTicks` and the guard's resources and labels are options; `nixgpu.sysfs.*` names the counters | The guard's grace and cooldown are not options; clnx reads `mem_info_*` by fixed names. `nixgpu.sysfs.*` is declared inside this module and read by nixllm, so it must move to another module, not vanish | code |
| 8 | No card sysfs | Acts on pod starvation alone (the card counts as full) | Holds (`card_not_full`) | by design (safer); documented here |
| 9 | Shape | One self-contained nixidy module for any Kubernetes GPU node | Needs NixOS on the GPU host, this repository's `conductor` module and nixvm's `cwld` follow service | open question (what nixgpu offers) |
| 10 | Proof | Contract bench and stress runs (see the module README) | Shed and restore proven on a throwaway Deployment with a synthetic observation; detection from real events not yet observed; `bench/` never run against the ladder | after 2-7: one live proof from a real event each |
| 11 | Restore after a cooldown | (no restore at all) | In code 2026-11-17 (cdct `e6691e5`, cwld `822da78`; nixgpu `7fcf3fd`, nixvm `ea74f94`): the pressure answer carries `wake_at`, the end of a running cooldown while a shed tenant waits, and the observer looks again then (a deadline, not a poll); deploy pending | code (a one-shot wake at the cooldown deadline) |
| 12 | Victims that hold nothing | Sheds by priority only, whatever the victim holds | The same: in the proof both shed tenants held no VRAM (a busybox probe, a broker with no model loaded), so the sheds relieved nothing and only caused an outage. Victim selection must count what a tenant holds, from DRM fdinfo per process (`drm-memory-vram`, `drm-memory-gtt` in `/proc/<pid>/fdinfo`, attributed to the pod through its cgroup), skip tenants below a threshold, and shed nothing when no running tenant holds enough to matter. Read-only on 2026-11-17: fdinfo works on srv (the compositor shows 110 MiB VRAM, 18 MiB GTT over 5 DRM clients; pod processes carry their pod UID in the cgroup path); a pod holding VRAM is still to be read (per-pod dmem accounting read 0 in June, per gpuwiki) | code |

`bench/` itself is compatible with the ladder: its tenants are Deployments
with the `gpu-*` classes, and the labels it sets are no longer needed (the
ladder selects by the requested resource). It has no automated GTT-spill
scenario: S8 (CONTRACT.md B9) is operator-scheduled and needs a person playing
a real game, so it cannot be the synthetic proof of gap 1. Its timing budgets
assume the watcher's 6 s tick.

## Live proof of gap 1 (2026-11-17, production RX 6800)

Not bench S8: that scenario is operator-scheduled and needs a person playing a
real game. A throwaway namespace instead: the victim a besteffort Deployment
(busybox, one compute slot), the load a bare pod (not a ladder tenant) that
creates amdgpu GEM objects through the render node, VRAM-domain ones to 89.6%
of 16368 MiB, then GTT-domain ones at 128 MiB every 3 s up to 1.5 GiB, held
60 s.

| Time (UTC) | What happened |
|---|---|
| 08:48:51 | victim ready; VRAM 191 MiB, GTT 26 MiB |
| 08:49:00 | shed the victim: `DesktopGttSpill { gtt_used 411 MiB, previous 155 MiB, starved_ticks: 2 }`, about 9 s after the load started |
| 08:49:19 | the spill went on (starved_ticks 5), so the next-lowest running tenant, the LLM broker (interactive), was shed too: the watcher's documented behaviour, incrementally until the spill stops. The synthetic spill cannot stop, and neither tenant held VRAM |
| 08:50:32 | the load exits (VRAM back to 191 MiB); the broker is restored at once, the highest rung first |
| 08:54:36 | the victim is restored, 4 minutes later (gap 11) |

VRAM never went above 89.6%, so the desktop sharing the card was not evicted;
the broker was down for 73 s.

## Known limit of the GTT signal

`mem_info_gtt_used` counts the amdgpu GTT manager's buffer objects, which is
what a graphics client's spill creates, and nothing else. Measured on the
production RX 6800 on 2026-11-17 from a throwaway pod (VRAM untouched at
185 MiB of 16368 MiB):

| Load | `mem_info_gtt_used` |
|---|---|
| 4 x 128 MiB of pinned host memory (`torch.Tensor.pin_memory`, ROCm's KFD userptr) | 27 -> 31 MiB |
| 4 x 128 MiB GEM objects in the GTT domain (`DRM_IOCTL_AMDGPU_GEM_CREATE` on the render node), one every 3 s | 27 -> 155 -> 283 -> 411 -> 539 MiB, back to 27 MiB on exit |

So the signal, in the watcher and in the ladder alike, sees a desktop's or a
game's spill and is blind to compute tenants' pinned host memory. That is the
intended scope (signal 2 is the desktop's), but a compute tenant that streams
through pinned memory never looks like spill pressure.
`studies/` only explains the watcher; nothing in it is executed.

## Closing this record

When every gap row is closed or decided, the module, its example and its
flake entry leave in one change; README, CONTRACT and the site are rewritten
around the ladder; and the bench scenarios are re-pointed at it.
