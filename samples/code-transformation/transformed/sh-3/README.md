# Access Log Report Transformation

This project is a Python transformation of the legacy `report-access-logs.sh` bash script.

## Plan and Mapping

The bash script's functionality was mapped to a Python package `report_access_logs` with the following structure:

- **Log Gathering and Parsing**: Handled by `LogParser` in `parser.py`. It uses `glob` for file discovery and `gzip` for compressed logs. A regex is used to extract the client, timestamp, status, URL, and response time.
- **Statistics Calculation**: Handled by `LogStats` in `stats.py`. It uses `collections.Counter` for frequency counting (status classes, URLs, clients) and maintains a list of response times to calculate the average and P95 percentile.
- **P95 Percentile**: To match the bash script's behavior (`NR==int(n*0.95+0.5)`), the Python implementation sorts the response times and selects the element at index `round(0.95 * total) - 1`.
- **Hourly Aggregation**: Log entries are grouped by the hour extracted from the timestamp.
- **Report Generation**: The `main.py` script orchestrates the process, writes the `hourly.csv` and `summary.txt` files, and prints the summary to stdout.
- **Notification System**: A pluggable `Notifier` interface was introduced in `notifier.py`. The default is `NoOpNotifier`, which does not send any alerts. An `EmailNotifier` is provided as an example implementation.

## Changes from Bash Script

1.  **Pluggable Notification**: Instead of calling the `mail` command directly, the program uses a `Notifier` interface.
2.  **Explicit Error Handling**: Malformed log lines are counted and reported to stderr instead of being silently ignored by `awk`.
3.  **Configurability**: Output directory, threshold, and email recipient are now configurable via command-line arguments.
4.  **Path Handling**: Uses `pathlib` for more robust filesystem operations.
5.  **Time Handling**: Uses `datetime` for date conversion and formatting.

## Verification

To verify the transformation, run the program against the sample data:

```bash
python3 -m report_access_logs.main ./legacy/bash/data 2026-12-08 --outdir ./tmp_report
```

Compare the resulting `tmp_report/summary.txt` and `tmp_report/hourly.csv` with the expected outputs in `legacy/bash/data/expected-2026-12-08/`.

## Running Tests

You can run the tests using `pytest`.

From the repository root:
```bash
pytest samples/code-transformation/transformed/sh-3
```

From the `transformed/sh-3/` directory:
```bash
cd samples/code-transformation/transformed/sh-3
pytest
```

