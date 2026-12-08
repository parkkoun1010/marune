# -*- coding: utf-8 -*-
"""Runs the approved Python model (U0 final.py over model.py) on scenarios from generate-scenarios.mjs and prints
what it proposes, in the output format of engine/scenario.js runScenario.

final.py is not part of this repository. Pass its folder in U0_DIR; it is imported as is and every module-level
setting it reads (items, categories, the usual week, tasks, windows, travel, 꼭 쉬는 시간) is replaced by the
scenario's before each run, so nothing of the week it ships with reaches the output.

    U0_DIR=<folder with final.py> python3 -B oracle_final.py scenarios.json > results.json
"""
import json
import os
import struct
import sys
from multiprocessing import Pool

sys.path.insert(0, os.environ['U0_DIR'])
import final as F  # noqa: E402
import model as M  # noqa: E402

KIND = {'routine': '루틴', 'project': '프로젝트', 'task': '할 일'}
PHASE = {'마감': 'deadline', '비율': 'balance'}


def hm(t):
    return f'{t // 60:02d}:{t % 60:02d}'


def load(sc):
    # final.py imported ITEM, ORDER and CATS by name, so they change in place; the rest is read through the modules.
    M.ITEM.clear()
    for it in sc['items']:
        M.ITEM[it['key']] = (it['category'], KIND[it['target']], it['shortenable'])
    M.ORDER[:] = list(M.ITEM) + [M.FREE]
    M.CATS[:] = sc['categories'] + [M.FREE]
    M.POOLS = F.POOLS = tuple(it['key'] for it in sc['items'] if it['target'] != 'routine')
    M.TEMPLATE = [dict(d=b['day'], s=b['start'], e=b['end'], typ=b['kind'], k=b['key'], id=b['id'], src='usual')
                  for b in sc['usualWeek']]
    M.BASE = dict.fromkeys(M.ORDER, 0)
    for x in M.TEMPLATE:
        if x['typ'] == 'item':
            M.BASE[x['k']] += x['e'] - x['s']
        elif x['typ'] == 'free':
            M.BASE[M.FREE] += x['e'] - x['s']
    M.LENGTHS = {k: sorted({x['e'] - x['s'] for x in M.TEMPLATE if x['typ'] == 'item' and x['k'] == k}) for k in M.ITEM}
    for k in M.ITEM:
        if M.kind(k) != '루틴':
            M.LENGTHS[k] = [30, 60, 90, 120, 150, 180]
    M.USUAL_STARTS = {k: sorted({x['s'] for x in M.TEMPLATE if x['typ'] == 'item' and x['k'] == k}) for k in M.ITEM}
    tasks = {}
    for t in sc['tasks']:
        tasks.setdefault(t['pool'], []).append(dict(name=t['name'], est=t['estimate'], due=t['due']))
    M.TASKS = tasks
    F.PROTECTED = [(b['day'], hm(b['start']), hm(b['end'])) for b in sc['usualWeek'] if b['kind'] == 'free' and b['protected']]
    confirmed = {}
    for it in sc['items']:
        av = it['availability']
        if av['kind'] == 'anytime':
            confirmed[it['key']] = {d: [(hm(M.A0), hm(M.A1))] for d in range(7)}
        elif av['kind'] == 'windows':
            confirmed[it['key']] = {int(d): [(hm(a), hm(z)) for a, z in ws] for d, ws in av['byDay'].items()}
    F.CONFIRMED = confirmed
    F.TRAVEL_AFTER = {it['key']: it['travelAfter'] for it in sc['items'] if it['travelAfter']}


def move(p):
    c = p['cut']
    return dict(phase=PHASE[p['phase']], day=p['d'], item=p['k'], start=p['s'], end=p['e'], travel=p.get('tr', 0),
                cut=dict(block=c['id'], item=c['k'], start=c['s'], end=c['e'], length=c['L0']) if c else None,
                removed=list(p.get('rm', [])), buffer=p['use'][0], empty=p['use'][1], free=p['use'][2],
                gain=struct.pack('>d', p['gain']).hex())


def report(st):
    n, _ = st.amounts()
    log = st.steplog[-1]
    bd = {k: M.BASE[k] + log['extra'].get(k, 0) for k in M.ORDER}
    due = {(p, t['name']): t['due'] for p, ts in st.tasks.items() for t in ts}
    return dict(
        extra=dict(sorted(log['extra'].items())),
        cover=[dict(pool=k.split('·')[0], task=k.split('·')[1], short=v['short'], protected=v['protected'])
               for k, v in log['cover'].items()],
        short=[dict(item=k, minutes=bd[k] - n[k]) for k in M.ITEM if bd[k] > n[k]],
        deadlines=[dict(pool=p, task=t, due=due[(p, t)], minutes=v) for (p, t), v in st.edf().items() if v > 0],
        free=n[M.FREE],
        protectedFree=sum(x['e'] - x['s'] for x in st.blocks if x.get('prot') and x['typ'] == 'free'),
    )


def blocks(st):
    out = []
    for x in sorted(st.blocks, key=lambda x: (x['d'], x['s'], x['id'])):
        source = PHASE[x['phase']] if x.get('src') == 'prop' else 'other'
        out.append([x['d'], x['s'], x['e'], x['id'], x['typ'], x['k'], source, bool(x.get('prot'))])
    return out


def run(sc):
    load(sc)
    st = F.Final('안 함' if any(s.get('assess') for s in sc['steps']) else 'C')
    steps = []
    for i, s in enumerate(sc['steps']):
        st.step = i
        st.now = s['now']
        if s['op'] == 'event':
            st.add_event(s['day'], s['start'], s['end'], s['name'], None)
        elif s['op'] == 'late':
            st.late(s['day'], s['wake'])
        elif s['op'] == 'overrun':
            st.overrun(s['day'], s['key'], s['start'], s['end'])
        elif s['op'] == 'estimate':
            st.task_est(s['pool'], s['name'], s['minutes'])
        st.check()
        before = len(st.props)
        st.replan()
        steps.append(dict(moves=[move(p) for p in st.props[before:]], report=report(st)))
    return dict(id=sc['id'], steps=steps, nextID=st.nid, blocks=blocks(st))


if __name__ == '__main__':
    scenarios = json.load(open(sys.argv[1]))
    with Pool() as pool:
        results = pool.map(run, scenarios, chunksize=1)
    json.dump(results, sys.stdout, ensure_ascii=False)
