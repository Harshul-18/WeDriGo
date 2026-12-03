import json,subprocess,datetime as dt,csv,sys
URL='https://fnsbxsrvsdsdojwe01-g3d8a4ajdmg4dtaw.westeurope-01.azurewebsites.net/api/timeseries/simulation/json'
VARS=['ia_bld1','lpi','r_100m','t_2m','tp','wg_100m','ws_100m']
def rows(path):
    return [r for r in csv.reader(l for l in open(path) if not l.startswith('#'))][1:]
sites={r[0]:(float(r[2]),float(r[3])) for r in rows('assets/sites.csv')}
out=[]
STEP=600000
# The 12 scenario periods, plus one week at all four sites for the manager's week planner demo.
PLANNER_WEEK='2025-03-24'
periods=[(sid,int(num),site,ini) for sid,num,task,site,att,ini,end in rows('assets/scenarios.csv')]
periods+=[('week_'+site,0,site,PLANNER_WEEK) for site in sites]
for sid,num,site,ini in periods:
    d0=dt.datetime.fromisoformat(ini).replace(tzinfo=dt.timezone.utc)
    days=5 if 1<=num<=3 else 6  # technicians: date_ini plus the next 5 days, for "Find the next safe day"
    frm=d0-dt.timedelta(hours=1); to=d0+dt.timedelta(days=days)
    ms=lambda x:int(x.timestamp()*1000)
    body=json.dumps({'from':ms(frm),'to':ms(to),'coordinates':[{'lat':sites[site][0],'lon':sites[site][1]}],'variables':VARS}).encode()
    raw=subprocess.run(['curl','-sS','-m','180','-X','POST','-H','Content-Type: application/json','--data-binary','@-',URL],input=body,capture_output=True,check=True).stdout
    data=json.loads(raw)['data']
    series={v['name']:{x['date']:x['value'] for x in v['series']} for v in data[0]['variables']} if data else {}
    times=sorted({t for s in series.values() for t in s})
    start=ms(frm); n=(ms(to)-start)//STEP+1
    def idx(t): return (ms(dt.datetime.fromisoformat(t.replace('Z','+00:00')))-start)//STEP
    vars_={v:[None]*n for v in VARS}
    for v,s in series.items():
        for t,val in s.items():
            i=idx(t)
            if 0<=i<n: vars_[v][i]=val
    # report
    work=[(i) for i in range(n) if 8<= (frm+dt.timedelta(minutes=10*i)).hour <17]
    miss={v:sum(1 for i in range(n) if vars_[v][i] is None) for v in VARS}
    lpi=[x for x in vars_['lpi'] if x is not None]; ia=[x for x in vars_['ia_bld1'] if x is not None]
    print(sid,site,ini,'steps',n,'missing',{k:v for k,v in miss.items() if v},'lpi max',max(lpi) if lpi else None,
          'ia: zero',sum(1 for x in ia if x==0),'tiny(0<x<0.01)',sum(1 for x in ia if 0<x<0.01),'>=0.01',sum(1 for x in ia if x>=0.01),'ia min nonzero',min([x for x in ia if x>0],default=None), flush=True)
    out.append({'scenario':sid,'siteId':site,'start':start,'stepMs':STEP,'vars':vars_})
json.dump({'note':"Bundled copy of the organisers' forecast: the 12 scenario periods and the week planner demo week, fetched once from their API.",'fetchedAt':dt.datetime.now(dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),'periods':out},open(sys.argv[1],'w'),separators=(',',':'))
