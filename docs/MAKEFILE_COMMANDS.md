# Makefile Commands

Short commands for running, testing and deploying the SkyPoints pipeline.

## Setup (once per terminal session)

```bash
cd /workspaces/skypoints-loyalty-pipeline
source .venv/bin/activate
export PATH="$HOME/.local/share/snowflake-cli/bin:$PATH"
```

The `export PATH` line makes the `snow` (Snowflake CLI) command available. Without it, every `snowflake-*` target fails with `snow: command not found` and `make` reports `Error 2`. It only lasts for the current terminal session, so repeat it after opening a new terminal.

Check the Snowflake connection:

```bash
snow connection test -c skypoints
```

Expected: `Status | OK`.

## Python commands

| Command | What it does | Expected result |
|---|---|---|
| `make install` | Installs the project and development tools (`pip install -e ".[dev]"`) | Installs without errors |
| `make test` | Runs all tests (`pytest`) | `82 passed` |
| `make lint` | Runs the Ruff linter (`ruff check .`) | `All checks passed!` |
| `make format` | Auto-fixes lint issues and formats the code | Files reformatted |
| `make run` | Runs the Python pipeline on `data/input`, writes to `data/output` | `Reconciled: YES` |
| `make profile` | Checks the AUS, USA and IND extracts for data-quality problems | A table of DQ issues |

Formatting check without changing files:

```bash
ruff format --check .
```

## Snowflake commands

These need the Snowflake CLI connection named `skypoints`.

| Command | What it does |
|---|---|
| `make snowflake-deploy` | Creates the database, schemas, tables, stage, file formats and streams (scripts `00` to `05`). Safe to repeat. |
| `make snowflake-load-raw` | Loads staged files into the RAW tables (`06`) |
| `make snowflake-stage-members` | Parses and types member records, derives Age and Stale_Member (`07`) |
| `make snowflake-validate-members` | Applies the member data-quality rules (`08`) |
| `make snowflake-publish-members` | Latest record wins, country moves, country tables (`09`) |
| `make snowflake-process-redemptions` | Flattens the JSON, validates, keeps the latest transaction state (`10`) |
| `make snowflake-assert` | Runs the 13 post-run assertions (`11`) |
| `make snowflake-run` | Runs `load-raw` → `stage-members` → `validate-members` → `publish-members` → `process-redemptions` → `assert` |

## Quick demo (about 3 minutes)

```bash
make test
make lint
rm -rf /tmp/demo && python -m skypoints run --input data/input --output /tmp/demo
make snowflake-assert
```

## Reading the output

### Python pipeline

`make run` writes to `data/output`, which keeps state from earlier runs. The report differs between a first run and a re-run:

| Run | Ignored (older than loaded data) | Country moves |
|---|---|---|
| First run into an empty folder | 0 | `member 223458 moved IND -> USA` |
| Re-run into the same folder | 1 | none |

A re-run records no new move because Ravi's older India record is ignored. This is expected, and it shows the pipeline is idempotent.

To see the country move, use a fresh output folder:

```bash
rm -rf /tmp/demo
python -m skypoints run --input data/input --output /tmp/demo
```

### Snowflake pipeline

`make snowflake-run` prints every SQL statement. To check only the result:

```bash
make snowflake-run > /tmp/snowflake_run.log 2>&1
grep -c "| PASS" /tmp/snowflake_run.log
grep -c "| FAIL" /tmp/snowflake_run.log
```

Expected: `13` and `0`.

After the files are already loaded, `COPY INTO` reports `Copy executed with 0 files processed`. This is expected, because Snowflake remembers which files it has loaded.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `snow: command not found`, then `make: *** Error 2` | The Snowflake CLI path is missing from this terminal | Run `export PATH="$HOME/.local/share/snowflake-cli/bin:$PATH"` |
| `(.venv)` missing from the prompt | The Python environment is not active | Run `source .venv/bin/activate` |
| `JWT token is invalid` | The Snowflake login name in `~/.snowflake/config.toml` is wrong | Set `user` to the Snowflake login name, then run `snow connection test -c skypoints` |
| `make snowflake-load-raw` loads nothing | The files are already loaded | Expected. Add new files to the stage to load more. |
| `Error 2` and the reason is unclear | A step inside `make` failed | Run `make <target> > /tmp/log.txt 2>&1`, then `grep -n -B2 -A8 -i error /tmp/log.txt` |

## Uploading input files to the Snowflake stage

Only needed if the stage is empty or new files must be loaded:

```bash
snow stage copy "data/input/SKYPOINTS_MEMBERS_*.txt" \
  "@SKYPOINTS.RAW.STG_SKYPOINTS_INBOUND/members/" \
  -c skypoints --overwrite

snow stage copy "data/input/SKYPOINTS_REDEMPTIONS_*.json" \
  "@SKYPOINTS.RAW.STG_SKYPOINTS_INBOUND/redemptions/" \
  -c skypoints --overwrite
```

Check what is in the stage:

```bash
snow sql -c skypoints -q "LIST @SKYPOINTS.RAW.STG_SKYPOINTS_INBOUND;"
```
