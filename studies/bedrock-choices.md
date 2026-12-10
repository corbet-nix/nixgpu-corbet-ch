# Bedrock choices: the scale-to-zero front and the GPU arbiter

The record of two choices that look hand-rolled from outside and are not accidents:
which component fronts a scale-to-zero app, and why GPU arbitration on a single
consumer card is built from a small reactive arbiter plus ordinary parts instead of an
off-the-shelf scheduler. It also lists the upstream developments that would change either
choice, so that the question "why not X?" has a written answer.

Status words below ("not implemented", "closed as a duplicate") describe the upstream
projects when this note was written. Check upstream before acting on a "when X lands" line.

## The scale-to-zero front

A front for an app that is scaled to zero must answer the first request itself: show a
waiting page, ask the app's controller to start it, and forward once the app is Ready.

| Option | Verdict | Reason |
|---|---|---|
| Caddy with the `sablier` plugin compiled in (what `ondemand-front` deploys) | chosen | one small proxy, a compiled-in plugin, no ingress controller needed |
| Traefik with the Sablier plugin | rejected | the plugin runs inside Traefik's plugin runtime, which brings the full ingress controller into a cluster that deliberately runs none |
| Proxy-Wasm filter on a service-mesh proxy | rejected | the supported hosts are either unsupported on the CNI's embedded Envoy or a heavier separate proxy with a VM per filter; the Wasm specification is experimental and Envoy itself is moving towards in-process dynamic modules, so a compiled-in Go plugin sits on the right side of that trend |

### The native alternative, and why it is not the default

On Cilium the native equivalent is a `CiliumEnvoyConfig` that adds an Envoy `ext_authz`
HTTP filter to the Envoy already in the datapath. A small always-on decision service
checks the app's readiness, triggers the 0 to 1 scale-up, and answers with
`503` plus `Retry-After` and the waiting page while the app is not Ready. That removes the
separate Caddy hop, its image, and the separate Sablier server.

It is not the default because a raw `CiliumEnvoyConfig` is unvalidated xDS: `kubectl apply`
succeeds while the Envoy installation can fail silently, with the error visible only in the
agent's log. On a user-facing path that is a real footgun.

The trigger to revisit is a typed, validated route filter: the Gateway API ExternalAuth
filter (GEP-1494) implemented by Cilium. At the time of writing Cilium does not implement
it; the request is tracked in cilium/cilium#23797 (the later issue #45704 was closed as
its duplicate).

## The GPU arbiter

The survey asked whether an existing system already does all three of: reactive priority
reclaim, scale-to-zero of idle tenants, and model residency, on one consumer GPU.

| Layer | Finding |
|---|---|
| Compute sharing | ROCm has no MPS equivalent, so processes on one card time-slice instead of co-executing |
| Partitioning | consumer RDNA2 has no SR-IOV, MxGPU or MIG |
| Scheduler tools | the NVIDIA-native stack (Run:ai/KAI-style schedulers, MIG and MPS sharing, vLLM production-stack) does not apply |
| Residency | llama-swap keeps one model resident per swap group, which is the right default on a 16 GiB card and never self-OOMs the LLM lane; a per-model TTL handles idle unload |

The gap is structural, so the arbiter stays small and reactive: measure live VRAM, rank
tenants by priority, end the lowest-priority compute tenant when a higher one is starved,
cool down, repeat (see `arbitration-model.md`). Everything else is ordinary parts: an LLM
broker with a catalogue derived from the model store, one API front door, and the
scale-to-zero front above. The behaviors this has to satisfy are in `../CONTRACT.md`.

## Developments to watch

| Item | Would change | What is known |
|---|---|---|
| `kvcached` (elastic KV-cache virtualization) | the destructive kill could become a graceful reclaim among co-resident LLM tenants | supports ROCm builds, but integrates with vLLM and SGLang, not llama.cpp; it would only cover LLM tenants, never a desktop or an image-generation tenant, so it narrows the arbiter and never replaces it |
| amdgpu TTM VRAM-oversubscription priority proposals | desktop graphics-VRAM arbitration would move into the kernel and shrink the arbiter's job | proposals on the amd-gfx list; watch for them landing |
| HAMi's per-pod VRAM cap and compute-unit mask on AMD | hard isolation instead of reactive kill | reported only as a proof of concept on a data-centre part; unproven on RDNA2 |
| Gateway API ExternalAuth in Cilium | the Caddy front could be retired for a typed route filter | see above |
