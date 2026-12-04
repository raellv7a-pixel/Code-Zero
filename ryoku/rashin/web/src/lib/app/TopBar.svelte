<!-- The family masthead, live service state and workspace navigation. -->
<script lang="ts">
  import { router, SHEETS } from "./router.svelte";
  import { chat, ryoku } from "$lib/chat/store.svelte";
  import { machine } from "$lib/state/machine.svelte";
  import { theme } from "$lib/state/theme.svelte";
  import NeedleFace from "$lib/fx/NeedleFace.svelte";
  import Lamp from "$lib/ui/Lamp.svelte";
  import Tooltip from "$lib/ui/Tooltip.svelte";
  import Icon from "$lib/ui/Icon.svelte";
  import { combinedPresence } from "./presence";

  const lanePresence = $derived(combinedPresence(machine.online, ryoku.state, chat.state, ryoku.connected, chat.connected));
  const mood = $derived(lanePresence.mood);
  const presence = $derived(lanePresence.label);
  const hermesOk = $derived.by(() => {
    const h = machine.status?.hermes as { installed?: boolean; ready?: boolean } | undefined;
    return h?.installed ? (h.ready === false ? "idle" : "ok") : "bad";
  });
  const prowlOk = $derived(Boolean((machine.status as { prowl?: { running?: boolean } } | null)?.prowl?.running));

  const timeFmt = new Intl.DateTimeFormat(undefined, { hour: "2-digit", minute: "2-digit" });
  let now = $state(new Date());
  $effect(() => {
    const t = setInterval(() => (now = new Date()), 15000);
    return () => clearInterval(t);
  });
</script>

<header class="chrome">
  <div class="masthead">
    <a class="brand" href="#/overview" aria-label="X IA overview">
      <span class="seal" class:liquid={theme.glass} aria-hidden="true"></span>
      <span class="brand-copy">
        <span class="t-label">Style-X / AI workspace</span>
        <span class="wordmark">X IA</span>
      </span>
    </a>

    <div class="presence">
      <a href="#/agent" class="needle" aria-label="The Needle: {presence}">
        <NeedleFace seed={ryoku.state.session.id || "the needle"} {mood} size={28} label="The Needle" />
        <span class="needle-word">{presence}</span>
      </a>
      <span class="lamps" aria-label="Services">
        <Tooltip text="X IA service"><Lamp state={machine.online ? "ok" : "bad"} /></Tooltip>
        <Tooltip text="Hermes agent"><Lamp state={hermesOk} /></Tooltip>
        <Tooltip text="Prowl gateway"><Lamp state={prowlOk ? "ok" : "idle"} /></Tooltip>
      </span>
      <span class="clock t-mono">{timeFmt.format(now)}</span>
    </div>
  </div>

  <nav class="sheets" aria-label="Workspace">
    <span class="nav-mark" aria-hidden="true"><Icon name="grid" size={17} /></span>
    {#each SHEETS as s (s.id)}
      <a href="#/{s.id}" class="sheet" class:on={router.sheet === s.id} aria-current={router.sheet === s.id ? "page" : undefined}>
        <span class="sheet-name">{s.label}</span>
      </a>
    {/each}
  </nav>
</header>

<style>
  .chrome { display: grid; gap: var(--s2); min-width: 0; }
  .masthead, .sheets {
    display: flex;
    align-items: center;
    min-width: 0;
    border: 1px solid var(--line-soft);
    border-radius: var(--island-radius);
    background: var(--panel);
  }
  .masthead {
    justify-content: space-between;
    gap: var(--s2);
    padding: var(--s2) var(--s3);
  }
  .brand { display: flex; align-items: center; min-width: 0; gap: var(--s3); }
  .seal {
    position: relative;
    width: var(--row-h);
    aspect-ratio: 1;
    flex: none;
    color: var(--sun);
  }
  .seal::before, .seal.liquid::after {
    content: "";
    position: absolute;
    inset: 0;
  }
  .seal::before {
    background-color: currentColor;
    mask: url("$brand/x-liquid/x-mark.svg") center / contain no-repeat;
  }
  .seal.liquid::after {
    background: url("$brand/x-liquid/x-glass.svg") center / contain no-repeat;
  }
  .brand-copy { display: grid; gap: var(--s1); }
  .brand-copy .t-label { line-height: 1.1; color: var(--ink-dim); }
  .wordmark { font: 600 var(--f-value)/1 var(--display); color: var(--ink); letter-spacing: -0.035em; }

  .sheets { gap: var(--s1); padding: var(--s1); overflow-x: auto; scroll-padding-inline: var(--s2); }
  .nav-mark {
    display: grid;
    place-items: center;
    align-self: stretch;
    flex: 0 0 var(--s6);
    margin-right: var(--s1);
    border-right: 1px solid var(--line-soft);
    color: var(--ink-faint);
  }
  .sheet {
    display: inline-flex;
    flex: none;
    align-items: center;
    min-height: max(var(--ctl-h), 2.1em);
    padding: var(--s1) var(--s3);
    border-radius: var(--radius);
    color: var(--ink-dim);
    white-space: nowrap;
    transition: background-color var(--t-fast) var(--ease), color var(--t-fast) var(--ease);
  }
  .sheet:focus-visible { outline-offset: -2px; }
  .sheet-name { font-size: var(--f-body); font-weight: 600; }
  .sheet:hover { color: var(--ink); background: var(--control); }
  .sheet.on { background: var(--accent); color: var(--on-accent); }
  .sheet.on:focus-visible { outline-color: var(--on-accent); }

  .presence { display: flex; align-items: center; gap: var(--s3); }
  .needle { display: inline-flex; align-items: center; gap: var(--s2); color: var(--ink-dim); border-radius: var(--radius); padding: var(--s1) var(--s2); transition: background-color var(--t-fast) var(--ease); }
  .needle:hover { background: var(--control); color: var(--ink); }
  .needle-word { font-size: var(--f-small); white-space: nowrap; }
  .lamps { display: inline-flex; gap: var(--s2); align-items: center; padding: var(--s2); border: 1px solid var(--line-soft); border-radius: var(--radius); background: var(--paper); }
  .clock { color: var(--ink-dim); font-variant-numeric: tabular-nums; white-space: nowrap; }
  @container (max-width: 600px) { .clock, .needle-word { display: none; } }
</style>
