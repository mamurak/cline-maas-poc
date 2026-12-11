from report_access_logs.parser import LogEntry
from report_access_logs.stats import LogStats


def test_stats_basic():
    stats = LogStats()
    stats.add_entry(LogEntry('1.1.1.1', '08/Dec/2026:10:00:00', '10', 'GET', '/a', '200', 100))
    stats.add_entry(LogEntry('1.1.1.1', '08/Dec/2026:10:05:00', '10', 'GET', '/a', '200', 200))
    stats.add_entry(LogEntry('2.2.2.2', '08/Dec/2026:11:00:00', '11', 'GET', '/b', '500', 300))
    
    summary = stats.get_summary()
    assert summary['total'] == 3
    assert summary['err5'] == 1
    assert summary['rate5'] == (1 * 100 / 3)
    assert summary['avg_rt'] == 200.0
    # P95 of [100, 200, 300]: n=3, idx=int(3*0.95+0.5)-1 = int(2.85+0.5)-1 = 3-1 = 2. sorted_rt[2] = 300.
    assert summary['p95_rt'] == 300
    assert summary['status_classes'] == [('2xx', 2), ('5xx', 1)]
    assert summary['top_urls'] == [('/a', 2), ('/b', 1)]
    assert summary['top_clients'] == [('1.1.1.1', 2), ('2.2.2.2', 1)]
    assert summary['hourly'] == [('10', {'requests': 2, 'errors_5xx': 0}), ('11', {'requests': 1, 'errors_5xx': 1})]

def test_p95_calculation():
    stats = LogStats()
    # Create 100 response times: 1 to 100
    for i in range(1, 101):
        stats.add_entry(LogEntry('1.1.1.1', '08/Dec/2026:10:00:00', '10', 'GET', '/a', '200', float(i)))
    
    summary = stats.get_summary()
    # n=100, idx=int(100*0.95+0.5)-1 = int(95.5)-1 = 95-1 = 94. sorted_rt[94] = 95.
    assert summary['p95_rt'] == 95.0
