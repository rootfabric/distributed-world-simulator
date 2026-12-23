"""Summarize captured Godot logs. Run with Python 3.10+."""
from pathlib import Path
from statistics import median
import json
import re

ROOT = Path(__file__).resolve().parent
IDS = ('stone', 'concrete', 'steel')
TAGS = ('simple', 'local', 'optimized')


def load(name, trailer):
    lines = (ROOT / (name + '.txt')).read_text(encoding='utf-8-sig').splitlines()
    assert '4.7.1.stable.double.custom_build.a13da4feb' in lines[0]
    assert re.fullmatch(trailer, lines[-1]), name
    assert not any(re.search(r'ERROR|FAIL|WARNING|TIMEOUT', line) for line in lines)
    return lines


def records(lines, name):
    return [json.loads(line[len(name)+1:]) for line in lines if line.startswith(name + ' ')]


def measure(shots):
    steps = sum(s['steps'] for s in shots)
    run_ms = sum(s['run_us'] for s in shots) / 1000
    result = dict(run_ms=run_ms, total_ms=run_ms, steps=steps,
                  mean_step_ms=run_ms/steps, peak=max(s['peak'] for s in shots),
                  slow_ms=max(s['slow_us'] for s in shots)/1000)
    if 'direct_us' in shots[0]:
        direct = [s['direct_us'] + s['pick_us'] for s in shots]
        result.update(total_ms=run_ms + sum(direct)/1000,
                      pick_hit_max_ms=max(direct)/1000, pick_hit_ms=sum(direct)/1000)
    return result


def sample(tag, i):
    lines = load(tag + str(i), 'BENCH series=9 failures=0')
    out = {}
    series = records(lines, 'SERIES')
    collapse = records(lines, 'COLLAPSE')
    assert [r['floors'] for r in collapse] == [3, 5]
    assert len(series) == 9
    for r in collapse:
        assert len(r['shots']) == 3
        assert [b['id'] for b in r['counts']] == list(IDS)
        data = measure(r['shots'])
        for index, shot in enumerate(r['shots'], 1):
            out[f"volley{r['floors']}_{index}"] = measure([shot])
        for key in ('bodies', 'parked', 'pairs', 'processed', 'ground', 'bends', 'splits'):
            data[key] = sum(b[key] for b in r['counts'])
        out[f"collapse{r['floors']}"] = data
    for n in (0, 3, 5):
        rows = [r for r in series if r['floors'] == n]
        assert [r['id'] for r in rows] == list(IDS)
        for r in rows:
            shots = r['shots']
            assert [s['energy'] for s in shots] == [24192, 24192, 241920]
            assert r['idle_visits'] == 0
            actions = [s['action'] for s in shots]
            if r['id'] == 'steel':
                assert set(actions) <= {'Изгиб стали', 'Разрыв стали'}
            else:
                assert set(actions) <= {'Трещина', 'Раскол обломка', 'Крошка'}
            data = measure(shots)
            data['bends'] = actions.count('Изгиб стали')
            data['tears'] = actions.count('Разрыв стали')
            data.update(first_kg=shots[0]['kg'], end_count=shots[-1]['count'])
            out[f"series{n}_{r['id']}"] = data
        out[f'series{n}'] = measure([s for r in rows for s in r['shots']])
        out[f'series{n}']['idle120_ms'] = median(r['idle120_us'] for r in rows)/1000
    return out


def buildings(tag):
    rows = records(load('building-' + tag, r'BUILDING_TEST \d+ errors 0'), 'TRIAL')
    assert len(rows) == 10
    losses = {}
    for r in rows:
        assert [h['material'] for h in r['houses']] == list(IDS)
        assert all(len(h['results']) == 3 for h in r['houses'])
        key = f"{r['levels']}_{'top' if r['upper'] else 'base'}_{int(r['energy'])}_{r['secondary']}"
        losses[key] = [h['results'][-1]['lost'] for h in r['houses']]
    assert len(losses) == 10
    return dict(losses=losses, max_mass_error_kg=max(r['worst_mass_error_kg'] for r in rows))


def summarize(simple, local, optimized):
    result = {t: dict(median=median(a), minimum=min(a), maximum=max(a))
              for t, a in zip(TAGS, (simple, local, optimized))}
    for t, a in zip(TAGS, (simple, local)):
        result[t]['change_pct'] = (median(optimized) / median(a) - 1) * 100 if median(a) else None
        result[t]['lower_runs'] = sum(v < u for u, v in zip(a, optimized))
    return result



# The final change clips crack decoration. Verify every non-timing field of
# the replay, including the number of physics steps and the selected masses.
def no_times(value):
    if isinstance(value, dict):
        return {k: no_times(v) for k, v in value.items() if not k.endswith('_us')}
    if isinstance(value, list):
        return [no_times(v) for v in value]
    return value


for src, dst, trailer, keys in [
        ('optimized1', 'final-rubble_bench', 'BENCH series=9 failures=0', ('COLLAPSE', 'SERIES')),
        ('building-optimized', 'final-building', r'BUILDING_TEST \d+ errors 0', ('TRIAL',))]:
    for key in keys:
        expected = records(load(src, trailer), key)
        actual = records(load(dst, trailer), key)
        assert expected and no_times(expected) == no_times(actual), key

runs = {tag: [sample(tag, i) for i in range(1, 7)] for tag in TAGS}
metrics = {}
for case, fields in runs['simple'][0].items():
    metrics[case] = {key: summarize(*[[r[case][key] for r in runs[t]] for t in TAGS])
                     for key in fields}
result = dict(metrics=metrics, buildings={t: buildings(t) for t in TAGS})
(ROOT / 'results.json').write_text(json.dumps(result, indent=2) + '\n', encoding='utf8', newline='\n')
