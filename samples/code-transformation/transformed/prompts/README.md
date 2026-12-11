# Prompts

The prompts sent to Cline for the results in this folder, verbatim and in the order they were
used. Each file was one new Cline task. The follow-up prompts carry the review findings for the
previous round.

| Order | PS-1 | SH-2 | SH-3 |
| --- | --- | --- | --- |
| 1, transformation | [`ps-1.txt`](ps-1.txt) | [`sh-2.txt`](sh-2.txt) | [`sh-3.txt`](sh-3.txt) |
| 2, first review | [`ps-1-fix.txt`](ps-1-fix.txt) | [`sh-2-fix.txt`](sh-2-fix.txt) | [`sh-3-fix.txt`](sh-3-fix.txt) |
| 3, second review | [`ps-1-fix2.txt`](ps-1-fix2.txt) | | [`sh-3-fix2.txt`](sh-3-fix2.txt) |
| 4, third review | | | [`sh-3-fix3.txt`](sh-3-fix3.txt) |

The tasks ran headless with Cline CLI in the Dev Spaces workspace, with
`samples/code-transformation/` as the working directory:

```bash
cline -P openai -m <model-name> --cwd /projects/<repository>/samples/code-transformation \
  --json --timeout 3600 --retries 5 "$(cat ps-1.txt)"
```

`-P openai` selects the OpenAI Compatible provider. Base URL and API key come from the Cline
settings in the workspace. Paths in the prompts (`/projects/cline-maas-poc`, `/home/user`) are the
Dev Spaces defaults for this repository; adjust them for another workspace. In the Cline
extension, paste the same text into a new task.

The first SH-3 task was interrupted by the token rate limit and restarted with this note appended
to `sh-3.txt`:

```text
Note: an earlier attempt of this task was interrupted. The output folder may already contain
partial results. Review what exists, keep what is correct, fix what is wrong, and complete all
requirements, including the final checks.
```
