"""Statistical safeguards, with independent expected distributions."""
import random
import json
import tempfile
import unittest
from pathlib import Path
from datetime import datetime, timezone
from campaign_analysis import analyze, compare, distribution, growing, quantile, stable, weighted_quantile


class StatisticalSafeguards(unittest.TestCase):
    def test_weighted_quantile_matches_expanded_samples(self):
        rng=random.Random(336)
        for _ in range(100):
            weighted=[(rng.randrange(100),rng.randrange(5)) for _ in range(12)]
            expanded=[value for value,weight in weighted for _ in range(weight)]
            for p in (.5,.95,.99):
                self.assertEqual(weighted_quantile(weighted,p),quantile(expanded,p))

    def test_ratios_distinguish_both_sides_of_five_percent(self):
        a=distribution([(t,100) for t in range(300)],300)
        for ratio in (1.04,1.06):
            b=distribution([(t,100*ratio) for t in range(300)],300)
            result=compare([(a,b)],.95,repetitions=128)
            self.assertAlmostEqual(result['ratio'],ratio)
            self.assertEqual(result['ratioCI95'],[ratio,ratio])

    def test_temporal_blocks_keep_correlated_bursts(self):
        # Half of the time blocks are slow; the CI must not collapse as it would
        # if a large number of duplicated requests were treated as independent.
        a=distribution([(t,10 if t<50 else 100) for t in range(100)],100)
        b=distribution([(t,10 if t<50 else 100) for t in range(100)],100)
        result=compare([(a,b)],.5,repetitions=256)
        self.assertLess(result['ratioCI95'][0],1)
        self.assertGreater(result['ratioCI95'][1],1)

    def test_empty_time_blocks_and_interval_boundaries_are_retained(self):
        samples,blocks=distribution([(0,1),(29,2),(30,999)],30)
        self.assertEqual(blocks,3)
        self.assertEqual(samples,[(1,0),(2,2)])

    def test_stability_and_growth_are_separate_checks(self):
        self.assertTrue(stable([0,0,0]))
        self.assertTrue(stable([100,104,102]))
        self.assertFalse(stable([100,120,105]))
        self.assertFalse(stable([0,1,0]))
        self.assertTrue(growing([100,110,121]))
        self.assertFalse(growing([100,120,100]))

    def test_complete_campaign_cannot_accept_a_measured_regression(self):
        for scale,decision in ((1.04,'accepted_for_this_focal_workload_only'),(1.06,'regression_observed')):
            with self.subTest(scale=scale), tempfile.TemporaryDirectory() as temporary:
                root=Path(temporary)
                order=['off','on','on','off','off','on']
                def write(path,value):
                    path.parent.mkdir(parents=True,exist_ok=True)
                    path.write_text(json.dumps(value),encoding='utf-8')
                def ndjson(path,values):
                    path.write_text('\n'.join(json.dumps(v) for v in values)+'\n',encoding='utf-8')
                def utc(t):return datetime.fromtimestamp(1794171000+t,timezone.utc).isoformat()
                for i,variant in enumerate(order):
                    run=root/str(i);runner=run/'refunds-100/k6'
                    factor=scale if variant=='on' else 1
                    config={'warmupSeconds':900,'seconds':1800,'ratePerMinute':30}
                    write(runner/'manifest.json',{'config':config,'exitCode':0})
                    write(runner/'summary.json',{'metrics':{'dropped_iterations':{'values':{'count':0}}}})
                    write(run/'manifest.json',{'jarSha256':'same-artifact','addedMetricsEnabled':variant=='on',
                                               'functionalValidation':'passed','backend':{'oomKilled':'false'}})
                    write(run/'fixture-manifest.json',{'seed':20261108,'same':'fixture'})
                    ndjson(runner/'requests.ndjson',[{'elapsedMs':t*1000,'timestamp':utc(t),'phase':'warmup' if t<900 else 'measure',
                            'latencyMs':10*factor,'success':True,'status':200,'expectedStatus':200} for t in range(0,2700,2)])
                    ndjson(run/'resources.ndjson',[{'timestamp':utc(t),'cpuUsageUsec':t*200000,'cpuThrottledUsec':0,
                                                    'rssKiB':1000*factor} for t in range(2700)])
                    ndjson(run/'generator.ndjson',[{'timestamp':utc(t),'cpuPercent':2} for t in range(0,2700,30)])
                    ndjson(run/'jvm.ndjson',[{'epochMs':(1794171000+t)*1000,'heapBytes':100,'compilationValue':50,
                                              'hasCompilation':True} for t in range(0,2700,5)])
                write(root/'campaign.json',{'runs':[{'variant':v,'directory':str(i)} for i,v in enumerate(order)]})
                result=analyze(root,repetitions=16)
                self.assertEqual(result['n'],{'off':2700,'on':2700})
                self.assertEqual(result['issues'],[])
                self.assertEqual(result['gate'],decision)
                self.assertFalse(result['p99Reliable'])


if __name__=='__main__':unittest.main()
