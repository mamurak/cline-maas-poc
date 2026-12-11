from collections import Counter
from typing import Any

from .parser import LogEntry


class LogStats:
    """Calculates statistics from log entries."""

    def __init__(self):
        self.total_requests = 0
        self.status_classes = Counter()
        self.urls = Counter()
        self.clients = Counter()
        self.response_times = []
        self.hourly_data = {} # hour -> {'requests': 0, 'errors_5xx': 0}

    def add_entry(self, entry: LogEntry):
        self.total_requests += 1
        
        # Status class (first digit)
        self.status_classes[f"{entry.status[0]}xx"] += 1
        
        # Top URLs and Clients
        self.urls[entry.url] += 1
        self.clients[entry.client] += 1
        
        # Response time
        self.response_times.append(entry.response_time)
        
        # Hourly data
        if entry.hour not in self.hourly_data:
            self.hourly_data[entry.hour] = {'requests': 0, 'errors_5xx': 0}
        
        self.hourly_data[entry.hour]['requests'] += 1
        if entry.status.startswith('5'):
            self.hourly_data[entry.hour]['errors_5xx'] += 1

    def get_summary(self) -> dict[str, Any]:
        if self.total_requests == 0:
            return {}

        # Average response time
        avg_rt = sum(self.response_times) / self.total_requests
        
        # P95 response time (exact bash logic: int(n*0.95+0.5))
        sorted_rt = sorted(self.response_times)
        p95_idx = int(self.total_requests * 0.95 + 0.5) - 1
        # Handle edge case where p95_idx might be out of bounds or < 0
        p95_rt = sorted_rt[max(0, min(p95_idx, self.total_requests - 1))]
        
        # 5xx rate
        err5 = self.status_classes.get('5xx', 0)
        rate5 = (err5 * 100) / self.total_requests
        
        # To match bash 'sort | uniq -c | sort -rn', we sort by (count, key) reverse
        sorted(self.status_classes.items(), key=lambda x: (x[1], x[0]), reverse=True)
        # Wait, status classes in expected output are 2xx, 3xx, 4xx, 5xx (alphabetical)
        # Let's check expected summary.txt again.
        # 2xx, 3xx, 4xx, 5xx.
        # So status classes are sorted alphabetically, NOT by count.
        # Bash script: `awk '{print substr($9,1,1)\"xx\"}' $TMP | sort | uniq -c | sort -k2 > $OUT/status.txt`
        # `sort -k2` sorts by the class name.
        status_classes_sorted = sorted(self.status_classes.items())

        sorted_urls = sorted(self.urls.items(), key=lambda x: (x[1], x[0]), reverse=True)
        sorted_clients = sorted(self.clients.items(), key=lambda x: (x[1], x[0]), reverse=True)
        
        return {
            'total': self.total_requests,
            'err5': err5,
            'rate5': rate5,
            'avg_rt': avg_rt,
            'p95_rt': p95_rt,
            'status_classes': status_classes_sorted,
            'top_urls': sorted_urls[:10],
            'top_clients': sorted_clients[:10],
            'hourly': sorted(self.hourly_data.items())
        }
