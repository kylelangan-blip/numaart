#!/usr/bin/env python3
"""Turn the output of queries/coach_profile.sql into per-advisor coaching profiles.

Usage: python3 profile.py <file holding the query's single string cell>

The query returns one string: lines starting 'A|' (one per advisor) and 'C|' (texts by
category). Store totals are summed here from the advisor lines (the query's own subtotal
rows come back NULL-keyed and are dropped by its join).
Prints a table and a suggested coaching bucket per advisor, plus the quadrant chart rows.
"""
import sys, json

COLS = "t place adv ros csi_n csi csi_e csi_l thanked txt ign act act_ign low_ign info_ign fc fc_ign aie ae ail al med p15".split()
MIN_ROS = 100

def main(path):
    lines = [l.strip() for l in open(path).read().replace('\\n', '\n').splitlines() if l.strip()]
    advs, cats = [], {}
    for l in lines:
        p = l.split('|')
        if p[0] == 'A':
            r = dict(zip(COLS, p))
            for k in COLS[3:]:
                r[k] = float(r[k]) if r[k] not in ('', None) else None
            advs.append(r)
        elif p[0] == 'C' and len(p) == 6:
            cats.setdefault(p[1], []).append({'tier': p[2], 'cat': p[3], 'n': int(p[4]), 'ign': int(p[5])})
        elif p[0] == 'C':  # store-wide rows (adv came back empty)
            cats.setdefault('_all', []).append({'tier': p[1], 'cat': p[2], 'n': int(p[3]), 'ign': int(p[4])})
    S = lambda k: sum(r[k] or 0 for r in advs)
    grp = {
        'act_rate_90d': S('act_ign') / S('act') * 100,
        'act_rate_late': S('ail') / S('al') * 100,
        'low_share': S('low_ign') / S('ign') * 100,
        'fc_rate': S('fc_ign') / S('fc') * 100,
        'thank_rate': S('thanked') / S('ros') * 100,
        'csi_90d': sum((r['csi'] or 0) * r['csi_n'] for r in advs) / S('csi_n'),
        'csi_late': sum((r['csi_l'] or 0) * r['csi_n'] for r in advs if r['csi_l']) / sum(r['csi_n'] for r in advs if r['csi_l']),
    }
    print('STORE', json.dumps({k: round(v, 1) for k, v in grp.items()}))
    print(f"{'advisor':20}{'ROs':>5}{'miss90':>7}{'missL':>7}{'lowShr':>7}{'thank%':>7}{'med':>6}{'<15m':>6}{'fc%':>6}{'csiE':>6}{'csiL':>6}  bucket / top misses")
    chart = []
    for r in sorted(advs, key=lambda r: (r['place'], r['adv'])):
        if r['ros'] < MIN_ROS:
            print(f"{r['adv']:20}{r['ros']:5.0f}  too few ROs to judge")
            continue
        miss90 = r['act_ign'] / r['act'] * 100
        missL = r['ail'] / r['al'] * 100 if r['al'] else 0
        csiL = r['csi_l'] or r['csi']
        hi_miss = missL > grp['act_rate_late']
        lo_csi = csiL < grp['csi_late']
        bucket = ('PRIORITY' if hi_miss and lo_csi else 'FIX THE HABIT' if hi_miss else
                  'COACH ON UPDATES' if lo_csi else 'KEEP DOING')
        top = sorted([c for c in cats.get(r['adv'], []) if c['tier'] == 'action' and c['ign']], key=lambda c: -c['ign'])[:3]
        tops = ', '.join(f"{c['cat']} {c['ign']}" for c in top)
        print(f"{r['adv']:20}{r['ros']:5.0f}{miss90:7.1f}{missL:7.1f}{r['low_ign']/max(r['ign'],1)*100:7.0f}{r['thanked']/r['ros']*100:7.0f}"
              f"{(r['med'] or 0):6.1f}{(r['p15'] or 0)*100:6.0f}{r['fc_ign']/max(r['fc'],1)*100:6.1f}{(r['csi_e'] or 0):6.1f}{csiL:6.1f}  {bucket} / {tops}")
        chart.append({'n': r['adv'], 'k': int(r['ail']), 'q': int(r['al']), 'm': round(missL, 1), 'c': round(csiL, 1), 'p': bucket == 'PRIORITY'})
    print('\nCHART_ROWS', json.dumps(chart))
    print('CHART_REF', json.dumps({'label': 'All advisors', 'm': round(grp['act_rate_late'], 1), 'c': round(grp['csi_late'], 1)}))

if __name__ == '__main__':
    main(sys.argv[1])
