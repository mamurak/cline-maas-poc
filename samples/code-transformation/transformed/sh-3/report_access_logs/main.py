import argparse
import os
import sys
from pathlib import Path

from .notifier import EmailNotifier, NoOpNotifier, Notifier
from .parser import LogParser
from .stats import LogStats


def main():
    parser = argparse.ArgumentParser(description="Daily summary of web server access logs")
    parser.add_argument("logdir", help="Directory containing access logs")
    parser.add_argument("date", help="Date for report (YYYY-MM-DD)")
    parser.add_argument("--outdir", default=None, help="Output directory (defaults to /var/tmp/access-report-DATE)")
    parser.add_argument("--threshold", type=float, default=2.0, help="5xx error rate threshold for alert (%)")
    parser.add_argument("--mailto", default=None, help="Email address for alerts")

    args = parser.parse_args()

    # Setup output directory
    if args.outdir:
        out_dir = Path(args.outdir)
    else:
        out_dir = Path(f"/var/tmp/access-report-{args.date}")

    try:
        out_dir.mkdir(parents=True, exist_ok=True)
    except PermissionError:
        print(f"Permission denied creating directory {out_dir}. Using current directory instead.")
        out_dir = Path(".")

    # Notifier setup
    notifier: Notifier = NoOpNotifier()
    if args.mailto:
        notifier = EmailNotifier(args.mailto)

    log_parser = LogParser(args.logdir)
    stats = LogStats()
    malformed_count = 0

    for entry, is_malformed in log_parser.parse_logs(args.date):
        if is_malformed:
            malformed_count += 1
        else:
            stats.add_entry(entry)

    if stats.total_requests == 0:
        print(f"no requests for {args.date}")
        sys.exit(0)

    if malformed_count > 0:
        print(f"Malformed lines: {malformed_count}", file=sys.stderr)

    summary_data = stats.get_summary()
    
    # Write hourly.csv
    hourly_csv_path = out_dir / "hourly.csv"
    with open(hourly_csv_path, "w", encoding="utf-8") as f:
        f.write("hour,requests,errors_5xx\n")
        f.writelines(f"{hour},{data['requests']},{data['errors_5xx']}\n" for hour, data in summary_data['hourly'])

    # Write summary.txt
    summary_txt_path = out_dir / "summary.txt"
    with open(summary_txt_path, "w", encoding="utf-8") as f:
        f.write(f"Access log report for {args.date}\n")
        f.write("==============================\n")
        f.write(f"Total requests : {summary_data['total']}\n")
        f.write(f"5xx errors     : {summary_data['err5']} ({summary_data['rate5']:.2f} %)\n")
        f.write(f"Avg resp time  : {summary_data['avg_rt']:.1f} ms\n")
        f.write(f"P95 resp time  : {int(summary_data['p95_rt'])} ms\n")
        f.write("\n")
        f.write("Status classes:\n")
        f.writelines(f"  {count:5} {cls}\n" for cls, count in summary_data['status_classes'])
        f.write("\n")
        f.write("Top URLs:\n")
        f.writelines(f"  {count:5} {url}\n" for url, count in summary_data['top_urls'])
        f.write("\n")
        f.write("Top clients:\n")
        f.writelines(f"  {count:5} {client}\n" for client, count in summary_data['top_clients'])

    # Print summary to stdout
    with open(summary_txt_path, "r", encoding="utf-8") as f:
        print(f.read())

    # Alert if 5xx rate > threshold
    if summary_data['rate5'] > args.threshold:
        with open(summary_txt_path, "r", encoding="utf-8") as f:
            msg = f.read()
        subject = f"[WARN] 5xx rate {summary_data['rate5']:.2f}% on {os.uname().nodename} for {args.date}"
        notifier.notify(subject, msg, attachment_path=str(hourly_csv_path))

if __name__ == "__main__":
    main()
