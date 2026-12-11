import os
import subprocess
import sys
from pathlib import Path


def test_output_comparison(tmp_path):
    # Derive paths relative to this test file
    test_file = Path(__file__).resolve()
    project_root = test_file.parent.parent
    repo_root = project_root.parent.parent
    log_dir = repo_root / 'legacy/bash/data'
    expected_dir = log_dir / 'expected-2026-12-08'
    out_dir = tmp_path / 'sh3-comparison-out'
    date = '2026-12-08'
    
    # Run the program
    cmd = [
        sys.executable, '-m', 'report_access_logs.main',
        str(log_dir), date, '--outdir', str(out_dir)
    ]
    env = os.environ.copy()
    env['PYTHONPATH'] = str(project_root)
    
    result = subprocess.run(cmd, check=False, env=env, capture_output=True, text=True)
    assert result.returncode == 0
    
    # Compare summary.txt
    actual_summary = out_dir / 'summary.txt'
    expected_summary = expected_dir / 'summary.txt'
    assert actual_summary.exists()
    assert actual_summary.read_text(encoding='utf-8') == expected_summary.read_text(encoding='utf-8')
    
    # Compare hourly.csv
    actual_hourly = out_dir / 'hourly.csv'
    expected_hourly = expected_dir / 'hourly.csv'
    assert actual_hourly.exists()
    assert actual_hourly.read_text(encoding='utf-8') == expected_hourly.read_text(encoding='utf-8')

