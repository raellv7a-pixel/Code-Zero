<!-- A status dot: hollow is idle, solid signals state, and a live job pulses. -->
<script lang="ts">
  interface Props {
    state: "ok" | "idle" | "bad" | "busy";
    label?: string;
  }

  let { state, label }: Props = $props();
</script>

<span class="lamp {state}" role="status" aria-label={label} title={label}></span>

<style>
  .lamp {
    display: inline-block;
    width: 8px;
    height: 8px;
    border-radius: 50%;
    border: 1px solid var(--ink-faint);
    background: transparent;
    flex: none;
    transition: background-color var(--t-mid) var(--ease), border-color var(--t-mid) var(--ease);
  }
  .ok { background: var(--tertiary); border-color: var(--tertiary); }
  .bad { background: var(--alert); border-color: var(--alert); }
  .busy { background: var(--accent); border-color: var(--accent); animation: lamp-breathe 1.6s var(--ease) infinite; }
  @keyframes lamp-breathe { 0%, 100% { opacity: 1; } 50% { opacity: 0.35; } }
</style>
