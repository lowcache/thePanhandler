<script lang="ts">
  import { onMount } from 'svelte';
  import { fetchSpeedTest, startSpeedTest, type SpeedRating, type SpeedTestState } from '../api';

  let test = $state<SpeedTestState | null>(null);
  let error = $state('');
  let starting = $state(false);
  let now = $state(Date.now());

  const running = $derived(starting || (test?.running ?? false));
  const last = $derived(test?.last ?? null);

  const ratingText: Record<SpeedRating, string> = {
    excellent: 'HD video calls, streaming, big downloads',
    good: 'Video calls and HD streaming',
    fair: 'Browsing and voice calls; video may stutter',
    poor: 'Basic browsing at best',
  };
  const ratingPill: Record<SpeedRating, string> = { excellent: 'full', good: 'full', fair: 'limited', poor: 'none' };

  async function refresh() {
    try {
      test = await fetchSpeedTest();
      error = '';
    } catch (e) {
      error = e instanceof Error ? e.message : 'Cannot read the speed test.';
    }
  }

  async function run() {
    starting = true;
    error = '';
    try {
      test = await startSpeedTest();
    } catch (e) {
      error = e instanceof Error ? e.message : 'Speed test did not start.';
    } finally {
      starting = false;
    }
  }

  function ago(iso: string): string {
    const s = Math.max(0, Math.round((now - Date.parse(iso)) / 1000));
    if (!Number.isFinite(s)) return '';
    if (s < 60) return 'just now';
    if (s < 3600) return `${Math.round(s / 60)} min ago`;
    return `${Math.round(s / 3600)} h ago`;
  }

  onMount(() => {
    refresh();
    // Fast while a run is in flight, slow otherwise.
    let timer: ReturnType<typeof setTimeout>;
    const tick = async () => {
      now = Date.now();
      if (!document.hidden) await refresh();
      timer = setTimeout(tick, running ? 2000 : 15000);
    };
    timer = setTimeout(tick, 2000);
    return () => clearTimeout(timer);
  });
</script>

<section class="card speed-card" aria-labelledby="speed-heading" aria-busy={running}>
  <div class="card-header">
    <h2 id="speed-heading" class="card-title">Speed Test</h2>
    {#if last?.rating && !running}
      <div class="pill pill-{ratingPill[last.rating]}" role="status">
        <span class="pill-dot"></span>
        <span>{last.rating}</span>
      </div>
    {/if}
  </div>

  {#if last && !last.error}
    <div class="metrics">
      <div class="metric"><span class="label">Down</span><span class="value font-mono">{last.downMbps.toFixed(1)}<small> Mbit/s</small></span></div>
      <div class="metric"><span class="label">Up</span><span class="value font-mono">{last.upMbps.toFixed(1)}<small> Mbit/s</small></span></div>
      <div class="metric"><span class="label">Latency</span><span class="value font-mono">{Math.round(last.latencyMs)}<small> ms</small></span></div>
      <div class="metric"><span class="label">Jitter</span><span class="value font-mono">{Math.round(last.jitterMs)}<small> ms</small></span></div>
    </div>
    {#if last.rating}<p class="verdict">{ratingText[last.rating]}</p>{/if}
  {:else if last?.error}
    <p role="alert">Last test failed: {last.error}</p>
  {:else if !running}
    <p class="muted">No test since boot.</p>
  {/if}

  {#if last}
    <p class="muted">
      {ago(last.finishedAt)} · through {last.mode === 'tor' ? 'Tor' : last.mode === 'direct' ? 'Direct' : 'unknown mode'}
    </p>
  {/if}

  <div class="actions">
    <button class="btn" disabled={running} onclick={run}>{running ? 'Testing… (~25 s)' : 'Run speed test'}</button>
    <span class="muted">Uses up to 35 MB of the uplink.</span>
  </div>
  {#if error}<p role="alert">{error}</p>{/if}
</section>

<style>
  .speed-card { display: flex; flex-direction: column; gap: var(--space-3); }
  .card-header { display: flex; align-items: center; justify-content: space-between; gap: var(--space-2); }
  .card-title { font-size: var(--font-size-md); font-weight: 600; color: var(--color-text-primary); }
  .metrics { display: grid; grid-template-columns: repeat(auto-fit, minmax(110px, 1fr)); gap: var(--space-3) var(--space-4); }
  .metric { display: flex; flex-direction: column; gap: 2px; }
  .label { font-size: var(--font-size-xs); color: var(--color-text-secondary); text-transform: uppercase; letter-spacing: 0.05em; }
  .value { font-size: var(--font-size-lg); color: var(--color-text-primary); }
  .value small { font-size: var(--font-size-xs); color: var(--color-text-secondary); }
  .verdict { font-size: var(--font-size-sm); color: var(--color-text-primary); }
  .muted { font-size: var(--font-size-xs); color: var(--color-text-muted); }
  .actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-3); }
</style>
