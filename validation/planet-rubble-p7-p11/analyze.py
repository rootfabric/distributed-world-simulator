"""Recompute the P7–P11 comparison from the raw logs, Python 3.10+."""
from pathlib import Path
from statistics import median
import json
import re

ROOT = Path(__file__).resolve().parent
TAGS = ('simple', 'local', 'optimized', 'grouped')
LANES = ['stone', 'concrete', 'steel']


def lines(name, trailer):
    text = (ROOT / (name + '.txt')).read_text(encoding='utf-8-sig')
    assert '4.7.1.stable.double.custom_build.a13da4feb' in text
    assert not re.search('FAIL|WARNING|ERROR|TIMEOUT', text), name
    assert re.fullmatch(trailer, text.splitlines()[-1]), name
    return text.splitlines()


def rows(log, kind):
    return [json.loads(line.split(' ', 1)[1]) for line in log if line.startswith(kind+' ')]


def elapsed(shots):
    steps = sum(s['steps'] for s in shots)
    run = sum(s['run_us'] for s in shots) / 1000
    direct = [(s.get('pick_us', 0)+s.get('direct_us', 0))/1000 for s in shots]
    return dict(steps=steps, total_ms=run+sum(direct), direct_ms=sum(direct),
                max_direct_ms=max(direct), motion_ms=run, mean_step_ms=run/steps,
                slow_ms=max(s['slow_us'] for s in shots)/1000, peak=max(s['peak'] for s in shots))


def sample(tag, number, fixed):
    name = ('layout-' if fixed else '') + tag + str(number)
    log = lines(name, 'LAYOUT failures=0' if fixed else 'BENCH series=9 failures=0')
    result = {}
    collapse = rows(log, 'COLLAPSE')
    assert [r['floors'] for r in collapse] == ([] if fixed else [3, 5])
    for r in collapse:
        assert len(r['shots']) == 3 and [b['id'] for b in r['counts']] == LANES
        case = elapsed(r['shots'])
        for key in ('parked', 'bodies', 'processed', 'pairs', 'ground', 'bends', 'splits', 'wakes'):
            case[key] = sum(b[key] for b in r['counts'])
        result['collapse'+str(r['floors'])] = case
    series = rows(log, 'SERIES')
    assert len(series) == (6 if fixed else 9)
    for n in ([3, 5] if fixed else [0, 3, 5]):
        group = [r for r in series if r['floors'] == n]
        assert [r['id'] for r in group] == LANES
        label = 'series'+str(n)
        for r in group:
            shots = r['shots']
            assert r['idle_visits'] == 0
            assert [s['energy'] for s in shots] == [24192, 24192, 241920]
            actions = [s['action'] for s in shots]
            assert set(actions) <= ({'Изгиб стали', 'Разрыв стали'} if r['id']=='steel'
                                    else {'Трещина', 'Раскол обломка', 'Крошка'})
            result[label+'_'+r['id']] = dict(elapsed(shots), first_kg=shots[0]['kg'],
                                             count=shots[-1]['count'], bends=actions.count('Изгиб стали'))
        result[label] = dict(elapsed([s for r in group for s in r['shots']]),
                             idle120_ms=median(r['idle120_us'] for r in group)/1000)
    return result


def compare(fixed):
    tags = TAGS[2:] if fixed else TAGS
    raw = {t: [sample(t, i, fixed) for i in range(1, 5)] for t in tags}
    summary = {}
    for label, case in raw['grouped'][0].items():
        summary[label] = {}
        for key in case:
            values = {t: [s[label][key] for s in raw[t]] for t in tags}
            if fixed and key=='first_kg':
                assert len(set(sum(values.values(), []))) == 1
            current = median(values['grouped'])
            summary[label][key] = {
                t: dict(median=median(v), low=min(v), high=max(v),
                        change_pct=100*(current/median(v)-1) if median(v) else None)
                for t, v in values.items()}
    return summary


def matrix(tag):
    log = lines('building-'+tag, r'BUILDING_TEST \d+ errors 0')
    trials = rows(log, 'TRIAL')
    out = {}
    for r in trials:
        assert [b['material'] for b in r['houses']] == LANES
        assert r['worst_mass_error_kg'] < 1e-6
        key = f"{r['levels']}_{r['upper']}_{int(r['energy'])}_{r['secondary']}"
        out[key] = [b['results'][-1]['lost'] for b in r['houses']]
    assert len(out)==10
    return out


data = dict(normal=compare(False), fixed=compare(True), matrix={t: matrix(t) for t in TAGS})
(ROOT/'results.json').write_text(json.dumps(data, indent=2)+'\n', encoding='utf8', newline='\n')
