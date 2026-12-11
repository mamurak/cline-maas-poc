import glob
import gzip
import re
from dataclasses import dataclass


@dataclass
class LogEntry:
    client: str
    timestamp: str
    hour: str
    method: str
    url: str
    status: str
    response_time: float

class LogParser:
    """Parses access logs in combined format with response time as the last field."""

    LOG_PATTERN = re.compile(r'^(\S+) \S+ \S+ \[([^\]]+)\] "(\S+) (\S+).*?" (\d{3}) \S+ .* (\d+)$')

    def __init__(self, log_dir: str):
        self.log_dir = log_dir

    def parse_logs(self, target_date_str: str):
        """Wrapper to handle the generator and the malformed count."""
        import datetime
        dt = datetime.datetime.strptime(target_date_str, '%Y-%m-%d')
        log_day = dt.strftime('%d/%b/%Y')

        files = glob.glob(f"{self.log_dir}/access.log*")

        for file_path in files:
            opener = gzip.open if file_path.endswith('.gz') else open
            try:
                with opener(file_path, 'rt', encoding='utf-8', errors='ignore') as f:
                    for line in f:
                        line = line.strip()
                        if not line:
                            continue
                        if f"[{log_day}" not in line:
                            continue

                        match = self.LOG_PATTERN.match(line)
                        if match:
                            client, timestamp, method, url, status, resp_time = match.groups()
                            try:
                                hour = timestamp.split(':')[1]
                                yield LogEntry(
                                    client=client,
                                    timestamp=timestamp,
                                    hour=hour,
                                    method=method,
                                    url=url.split('?')[0],
                                    status=status,
                                    response_time=float(resp_time)
                                ), False # Not malformed
                            except (IndexError, ValueError):
                                yield None, True # Malformed
                        else:
                            yield None, True # Malformed
            except (OSError, gzip.BadGzipFile):
                continue
