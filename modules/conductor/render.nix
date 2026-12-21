# SPDX-License-Identifier: MIT OR Apache-2.0
# render.nix — pure functions from the conductor options to the data files the software reads.
# Kept apart from the NixOS wiring so checks can read the rendered values directly.
{ lib }:
rec {
  # "0660" -> 432. systemd takes the string, the daemon's config takes the number.
  octal = s: lib.foldl' (acc: c: acc * 8 + lib.toInt c) 0 (lib.stringToCharacters s);

  kernelOf = name: if name == "host" then "host" else { guest = name; };

  # The daemon's configuration (cdct `Config`, JSON; a missing field keeps the crate's default).
  daemonConfig =
    {
      cfg,
      hostName,
    }:
    {
      state = "${cfg.stateDir}/holders.json";
      socket = toString cfg.socket.path;
      host = hostName;
      gpu_device = cfg.gpu.name;
      socket_mode = octal cfg.socket.mode;
      policy = {
        memory = {
          gpu_vm_claim_mib = cfg.policy.memory.gpuVmClaimMiB;
          swap = {
            enabled = cfg.policy.memory.swap.enable;
            max_gap_mib = cfg.policy.memory.swap.maxGapMiB;
            some_avg10_limit = cfg.policy.memory.swap.someAvg10Limit;
            full_avg10_limit = cfg.policy.memory.swap.fullAvg10Limit;
          };
        };
        gpu = {
          vram_full_fraction = cfg.policy.ladder.vramFullFraction;
          gtt_delta_bytes = cfg.policy.ladder.gttDeltaBytes;
          grace_ticks = cfg.policy.ladder.graceTicks;
          cooldown_secs = cfg.policy.ladder.cooldownSecs;
          desktop_priority = cfg.policy.ladder.desktopPriority;
          broker_priority = cfg.policy.ladder.brokerPriority;
          guard_grace_ticks = cfg.policy.ladder.guardGraceTicks;
          guard_cooldown_secs = cfg.policy.ladder.guardCooldownSecs;
        };
      };
      instances = lib.mapAttrsToList (
        id: i:
        {
          inherit id;
          inherit (i) class;
          guest_os = i.guestOs;
        }
        // lib.optionalAttrs (i.install != null) { inherit (i) install; }
        // lib.optionalAttrs (i.memoryMiB != null) { memory_mib = i.memoryMiB; }
        // lib.optionalAttrs (i.residentMiB != null) { resident_mib = i.residentMiB; }
        // lib.optionalAttrs (i.channel != null) { channel = toString i.channel; }
      ) cfg.instances;
      tenants = lib.mapAttrsToList (id: t: {
        inherit id;
        inherit (t) ladder;
      }) cfg.tenants;
      targets = lib.mapAttrsToList (name: t: {
        inherit name;
        inherit (t) label holder;
        kernel = kernelOf t.kernel;
      }) cfg.targets;
    };

  # The GPU inventory: the declared fact `cdct` and `clnx` read. Functions are sorted by address so
  # the file does not depend on declaration order.
  inventory = cfg: {
    schema = 1;
    name = cfg.gpu.name;
    # the card's functions, then the devices rented out with it (marked): every entry is handed over and returned together
    functions =
      map (f: { inherit (f) address role; }) (lib.sort (a: b: a.address < b.address) cfg.gpu.functions)
      ++ map (r: {
        inherit (r) address role;
        rented = true;
      }) (lib.sort (a: b: a.address < b.address) cfg.gpu.rented);
  };

  # Eval-time coherence: every message names the option that is wrong.
  problems =
    cfg:
    let
      fns = cfg.gpu.functions;
      addrs = map (f: f.address) fns;
      rentedAddrs = map (r: r.address) cfg.gpu.rented;
      slot = a: builtins.substring 0 (builtins.stringLength a - 2) a;
      videos = lib.filter (f: f.role == "video") fns;
      channels = lib.filter (c: c != null) (lib.mapAttrsToList (_: i: i.channel) cfg.instances);
      p = cfg.policy.memory;
      doorStreams = lib.mapAttrsToList (_: d: toString d.listenStream) cfg.doors;
    in
    lib.optional (
      !(lib.hasPrefix "/var/lib/" (toString cfg.stateDir))
    ) "nixgpu.conductor.stateDir must be under /var/lib (it is a systemd StateDirectory)"
    ++ lib.optional (
      fns == [ ]
    ) "nixgpu.conductor.gpu.functions is empty: declare the PCI functions that form the GPU"
    ++ lib.optional (
      fns != [ ] && lib.length videos != 1
    ) "nixgpu.conductor.gpu.functions must name exactly one function with role \"video\""
    ++ lib.optional (
      lib.length (lib.unique addrs) != lib.length addrs
    ) "nixgpu.conductor.gpu.functions lists a PCI address twice"
    ++
      lib.optional (lib.length (lib.unique (map slot addrs)) > 1)
        "nixgpu.conductor.gpu.functions spans more than one PCI slot: one GPU is the functions of one slot"
    ++ lib.optional (
      lib.length (lib.unique (addrs ++ rentedAddrs)) != lib.length (addrs ++ rentedAddrs)
    ) "nixgpu.conductor.gpu.rented names an address twice or one of the card's functions"
    ++ lib.optional (lib.any (a: lib.elem (slot a) (map slot addrs))
      rentedAddrs
    ) "nixgpu.conductor.gpu.rented names a function of the card's own slot: declare it in gpu.functions"
    ++ map (
      a: "nixgpu.conductor.gpu: ${a} is in hostOnly (it always stays with the host) and may not be passed"
    ) (lib.filter (a: lib.elem a cfg.gpu.hostOnly) (addrs ++ rentedAddrs))
    ++ lib.concatLists (
      lib.mapAttrsToList (
        name: t:
        lib.optional (t.kernel != "host" && !(cfg.instances ? ${t.kernel}))
          "nixgpu.conductor.targets.${name}.kernel names \"${t.kernel}\", which is neither \"host\" nor a declared instance"
      ) cfg.targets
    )
    ++ lib.optional (
      lib.length (lib.unique channels) != lib.length channels
    ) "nixgpu.conductor.instances share a channel socket path"
    ++ lib.optional (lib.any (
      c: !(lib.hasPrefix "/" (toString c))
    ) channels) "nixgpu.conductor.instances.*.channel must be an absolute path"
    ++
      lib.optional (p.swap.enable && p.swap.someAvg10Limit < p.swap.fullAvg10Limit)
        "nixgpu.conductor.policy.memory.swap: someAvg10Limit is below fullAvg10Limit (`some` is always at least `full`)"
    ++ lib.concatLists (
      lib.mapAttrsToList (
        name: i:
        lib.optional (i.class == "desktop" && i.memoryMiB != null && i.memoryMiB != p.gpuVmClaimMiB)
          "nixgpu.conductor.instances.${name}: a desktop-class instance is a GPU slot and its memoryMiB must equal policy.memory.gpuVmClaimMiB (${toString p.gpuVmClaimMiB})"
      ) cfg.instances
    )
    # Door coherence: every door has a valid name and an absolute socket path that collides with
    # neither the control socket nor another door.
    ++ lib.concatLists (
      lib.mapAttrsToList (
        name: d:
        lib.optional (
          lib.match "[a-zA-Z0-9_-]+" name == null
        ) "nixgpu.conductor.doors.${name}: door name must match [a-zA-Z0-9_-]+"
        ++ lib.optional (
          !(lib.hasPrefix "/" (toString d.listenStream))
        ) "nixgpu.conductor.doors.${name}.listenStream must be an absolute path"
        ++ lib.optional (
          toString d.listenStream == toString cfg.socket.path
        ) "nixgpu.conductor.doors.${name}.listenStream collides with nixgpu.conductor.socket.path"
      ) cfg.doors
    )
    ++ lib.optional (
      lib.length (lib.unique doorStreams) != lib.length doorStreams
    ) "nixgpu.conductor.doors share a listenStream socket path";
}
