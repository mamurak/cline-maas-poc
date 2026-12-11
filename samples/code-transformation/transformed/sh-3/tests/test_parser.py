from report_access_logs.parser import LogParser


def test_parse_single_line():
    parser = LogParser("/tmp")
    # Real line from legacy/bash/data/access.log
    line = '198.51.100.6 - - [08/Dec/2026:00:28:44 +0100] "GET /reports/daily HTTP/1.1" 200 18728 "-" "Mozilla/5.0 (X11; Linux x86_64)" 13'
    match = parser.LOG_PATTERN.match(line)
    assert match is not None
    client, timestamp, method, url, status, resp_time = match.groups()
    assert client == '198.51.100.6'
    assert timestamp == '08/Dec/2026:00:28:44 +0100'
    assert method == 'GET'
    assert url == '/reports/daily'
    assert status == '200'
    assert resp_time == '13'

def test_parse_malformed_line():
    parser = LogParser("/tmp")
    line = 'This is a malformed log line'
    match = parser.LOG_PATTERN.match(line)
    assert match is None

def test_url_cleaning():
    # Testing that URL is cleaned from query string
    parser = LogParser("/tmp")
    # Real line from legacy/bash/data/access.log with query string
    line = '198.51.100.5 - - [08/Dec/2026:02:00:40 +0100] "GET /api/v1/tickets?page=2 HTTP/1.1" 200 6931 "-" "curl/8.5.0" 70'
    match = parser.LOG_PATTERN.match(line)
    assert match is not None
    url = match.group(4).split('?')[0]
    assert url == '/api/v1/tickets'

