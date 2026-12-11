import os
import subprocess
import sys
from pathlib import Path


def test_malformed_lines(tmp_path):
    # Setup temporary log directory
    log_dir = tmp_path / 'logs'
    log_dir.mkdir()
    access_log = log_dir / 'access.log'
    
    # Two real lines and one malformed line
    # Date is 08/Dec/2026
    lines = [
        '198.51.100.6 - - [08/Dec/2026:00:28:44 +0100] "GET /reports/daily HTTP/1.1" 200 18728 "-" "Mozilla/5.0 (X11; Linux x86_64)" 13\n',
        '192.0.2.40 - - [08/Dec/2026:01:08:44 +0100] "GET / HTTP/1.1" 200 47436 "-" "Mozilla/5.0 (Windows NT 10.0; Win64; x64)" 121\n',
        '198.51.100.6 - - [08/Dec/2026:00:28:44 +0100] "GET /broken HTTP/1.1" 200 18728 "-" "Mozilla/5.0" MALFORMED\n'
    ]
    access_log.write_text(''.join(lines), encoding='utf-8')
    
    # Setup output directory
    out_dir = tmp_path / 'out'
    out_dir.mkdir()
    
    date = '2026-12-08'
    
    # Derive project root for PYTHONPATH
    test_file = Path(__file__).resolve()
    project_root = test_file.parent.parent
    
    # Run the program
    cmd = [
        sys.executable, '-m', 'report_access_logs.main',
        str(log_dir), date, '--outdir', str(out_dir)
    ]
    env = os.environ.copy()
    env['PYTHONPATH'] = str(project_root)
    
    result = subprocess.run(cmd, check=False, env=env, capture_output=True, text=True)
    
    assert result.returncode == 0
    assert 'Malformed lines: 1' in result.stderr
