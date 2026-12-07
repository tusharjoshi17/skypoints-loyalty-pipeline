# Testing

The project is tested at four levels: automated Python tests, Snowflake assertions, rerun (idempotency) checks, and code-quality checks in CI.

## Run the tests

```bash
make test                          # all 82 tests (pytest)
pytest tests/test_staging.py -v    # one file, verbose
pytest -k stale                    # only tests whose name contains "stale"
make lint                          # Ruff lint
ruff format --check .              # formatting check
```

Expected: `82 passed` and `All checks passed!`.

## Python tests (82)

| Test file | Tests | What it checks |
|---|---:|---|
| `tests/test_countries.py` | 8 | Country codes are normalised (`AU` to `AUS`, `PHIL` to `PHL`) and routed to the right table. An unknown country fails loudly instead of being dropped. |
| `tests/test_file_naming.py` | 6 | The business date and extract time are read from the file name. Month 13, a wrong extension, a missing time and the wrong feed type are rejected. |
| `tests/test_parser.py` | 8 | Columns are mapped by header name. A missing `Post_Code` becomes NULL with a warning. A row with the wrong field count is rejected, not shifted. A file with no header fails. |
| `tests/test_staging.py` | 11 | Age is calculated correctly (birthday today, day before, 29 February). Stale is more than 90 days, so 90 is not stale and 91 is stale. A member who never flew is judged on enrollment date. |
| `tests/test_validations.py` | 18 | Each data-quality rule fires with the right severity: mandatory fields, invalid dates, length limits, unroutable country, tier and active flag, future dates, duplicate IDs, non-unique member name, short member IDs. |
| `tests/test_routing.py` | 6 | Latest record wins (same file, across days, same-day extracts). A member who moved country is removed from the old table. An older late-arriving file does not overwrite newer data. |
| `tests/test_redemptions.py` | 6 | JSON is flattened to one row per transaction. Single object, array and NDJSON are all read. Invalid miles, status and dates are rejected. A later feed replaces an earlier status. Orphan members are flagged. |
| `tests/test_country_extracts.py` | 12 | The AUS, USA and IND adapters. `2021-13-13` stays invalid, `1052022` is flagged ambiguous, `1/1/2022` is parsed, and the text `NULL` becomes a real NULL. |
| `tests/test_pipeline_end_to_end.py` | 7 | The whole pipeline on the sample files: all 12 rows reconcile, a moved member is in one country table only, rejected rows never reach a country table, a rerun changes nothing, and replaying an old file does not undo a move. |

`tests/conftest.py` holds shared helpers such as `make_member`, which builds a valid member so each test changes only the field it cares about.

## Kinds of tests

| Kind | Meaning | Example here |
|---|---|---|
| Unit | One small function on its own | Age, Stale, country normalisation |
| Boundary | The exact limit where behaviour changes | 90 versus 91 days |
| Negative | Bad input on purpose | Missing ID, month 13, negative miles |
| Parametrized | One test over many inputs | Six country codes in one test |
| End to end | The whole pipeline on sample files | `test_pipeline_end_to_end.py` |
| Idempotency | Running twice gives the same result | Rerun and replay-old-file tests |

## Snowflake assertions (13)

```bash
make snowflake-assert
```

`sql/11_assertions.sql` prints PASS or FAIL for each check:

1. Every staged member row is accounted for (published, rejected or superseded)
2. Current member count is 7
3. Current member IDs are unique
4. Country tables add up to `MEMBER_CURRENT`
5. Ravi (`223458`) is in the USA
6. Ravi is not in the India table
7. Ravi's country move is audited
8. Priya (`223460`) has her latest record
9. Current redemption count is 4
10. `RX10092` has its latest status, COMPLETED
11. The invalid redemption `RX20002` is excluded
12. The invalid-miles finding is audited
13. The orphan-redemption finding is audited

Expected: 13 PASS, 0 FAIL.

## Rerun (idempotency) checks

| Check | Result |
|---|---|
| Second `COPY INTO` | 0 files processed |
| Second member `MERGE` | 0 rows inserted, 0 updated |
| Second redemption `MERGE` | 0 rows inserted, 0 updated |
| Member DQ checks rebuilt | Same count, not doubled |
| Country move audit after a rerun | Still recorded |
| Second `make snowflake-deploy` | Configuration rows unchanged |

## Continuous Integration

`.github/workflows/ci.yml` runs on every push and pull request to `main`: Ruff lint, Ruff format check, pytest, the local pipeline, and a check that the run report says `Reconciled: YES`.
