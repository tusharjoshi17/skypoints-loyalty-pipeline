# SkyPoints – Live Demo Runbook

Two live demos:

- **Demo 1:** run the existing pipeline end to end and show it works (≈10 min)
- **Demo 2:** make a change test-first, then run it to prove the change works (≈15 min)

Every step has: **▶ RUN** (the command), **✅ EXPECT** (what appears), **💬 SAY** (one line).

---

## 0. Setup (do this BEFORE sharing your screen)

```bash
cd /workspaces/skypoints-loyalty-pipeline
source .venv/bin/activate
export PATH="$HOME/.local/share/snowflake-cli/bin:$PATH"
git switch main && git pull
git status
snow connection test -c skypoints
clear
```

✅ EXPECT: `working tree clean` and `Status | OK`

Also open: **Snowsight** (SQL worksheet) and **GitHub** (Actions tab).

---

# DEMO 1 – Run the existing pipeline

### Step 1 – Quality gate

▶ RUN
```bash
pytest
ruff check . && ruff format --check .
```
✅ EXPECT: `82 passed` · `All checks passed!` · `already formatted`

💬 SAY: "First, the safety net: 82 tests, plus lint and formatting. The same checks run in CI on every pull request."

---

### Step 2 – Run the Python pipeline from scratch

▶ RUN
```bash
rm -rf /tmp/demo1
python -m skypoints run --input data/input --output /tmp/demo1
```
✅ EXPECT (in the printed report):
- `Detail rows read | 12`
- `**Reconciled** | **YES**`
- `member 223458 moved IND -> USA`
- Country tables: AUS 1, CAN 1, IND 1, PHL 1, USA 3
- `current transactions: 4` · `rejected transactions: 1`

💬 SAY: "It read both days of files, rejected 3 bad records, applied latest-record-wins, moved Ravi from India to the USA, and every one of the 12 rows is accounted for."

---

### Step 3 – Prove it is safe to re-run (idempotency)

▶ RUN
```bash
python -m skypoints run --input data/input --output /tmp/demo1 | grep -E "Reconciled|Ignored|moved|none"
```
✅ EXPECT: `Reconciled YES`, `Ignored (older than loaded data) | 1`, Country moves `- none`

💬 SAY: "Running again changes nothing: the older India record is ignored and no duplicate move is recorded."

---

### Step 4 – Run the Snowflake pipeline

▶ RUN
```bash
make snowflake-run > /tmp/sf_run.log 2>&1
grep -E "files processed|LOADED" /tmp/sf_run.log
grep -c "| PASS" /tmp/sf_run.log
grep -c "| FAIL" /tmp/sf_run.log
```
✅ EXPECT: `Copy executed with 0 files processed` · `13` · `0`

💬 SAY: "This runs the whole Snowflake pipeline: load, stage, validate, publish, flatten the JSON, then 13 assertions. COPY loaded 0 files because they were already loaded, so it's idempotent. 13 pass, 0 fail."

---

### Step 5 – Show the result in Snowflake (Snowsight)

▶ RUN (one at a time)
```sql
USE WAREHOUSE SKYPOINTS_ETL_WH;
USE DATABASE SKYPOINTS;

-- 1. Final trusted members (7)
SELECT member_id, member_name, country_code, tier_code, age, is_stale_member
FROM CORE.MEMBER_CURRENT ORDER BY member_id;

-- 2. Ravi moved India -> USA
SELECT * FROM AUDIT.MEMBER_COUNTRY_MOVES;

-- 3. Every row accounted for: 7 + 3 + 2 = 12
SELECT dq_status, COUNT(*) FROM STAGING.MEMBER_STG GROUP BY 1;

-- 4. Final redemptions (4), RX10092 = COMPLETED
SELECT txn_id, member_id, miles_redeemed, status, feed_date
FROM CORE.REDEMPTION_TXN ORDER BY txn_id;
```

💬 SAY: "That's the full pipeline running live in Python and Snowflake. Now let me make a change."

---

# DEMO 2 – Make a change and prove it works

### The scenario

💬 SAY: "The partner airline starts sending a new redemption status: **REFUNDED**. Today our pipeline rejects it. I'll show the failure first, then fix it test-first, then run it again."

---

### Step 1 – Simulate the new partner file (Day 3)

We copy the inputs to a temp folder so the repo's sample data is untouched.

▶ RUN
```bash
rm -rf /tmp/demo_input && cp -r data/input /tmp/demo_input

cat > /tmp/demo_input/SKYPOINTS_REDEMPTIONS_20240117_020000.json <<'EOF'
{"member_id": "223457", "feed_date": "20240117", "redemptions": [{"txn_id": "RX10091", "txn_date": "20240110", "partner": "AeroLink", "miles_redeemed": 12000, "status": "REFUNDED"}]}
EOF

cat /tmp/demo_input/SKYPOINTS_REDEMPTIONS_20240117_020000.json
```

💬 SAY: "On Day 3 the partner tells us transaction RX10091 was refunded."

---

### Step 2 – BEFORE: show it is rejected today

▶ RUN
```bash
rm -rf /tmp/before
python -m skypoints run --input /tmp/demo_input --output /tmp/before > /dev/null
grep -E "INVALID_STATUS|rejected transactions" /tmp/before/dq/run_report.md
grep RX10091 /tmp/before/redemptions/redemptions_flat.csv
```
✅ EXPECT:
- `| ERROR | INVALID_STATUS | 1 |`
- `- rejected transactions: 2`
- RX10091 still shows `COMPLETED`

💬 SAY: "Today the refund is rejected as an invalid status, so RX10091 wrongly stays COMPLETED."

---

### Step 3 – Create a branch

▶ RUN
```bash
git switch -c feat/refunded-status
```
💬 SAY: "I never change main directly."

---

### Step 4 – 🔴 RED: write the test first

▶ RUN
```bash
code tests/test_redemptions.py
```
Add at the **bottom** of the file and save (`Ctrl+S`):
```python
def test_refunded_status_is_accepted():
    rows, issues = flatten_redemptions([txn(status="REFUNDED")], "f.json")

    assert issues == []
    assert rows[0].status == "REFUNDED"
```

▶ RUN
```bash
pytest -k refunded -v
```
✅ EXPECT: `FAILED`

💬 SAY: "The test fails for the right reason, which proves it really tests the behaviour."

---

### Step 5 – 🟢 GREEN: the smallest change

▶ RUN
```bash
grep -n "VALID_STATUSES =" src/skypoints/redemptions.py
code src/skypoints/redemptions.py
```
Change the line to:
```python
VALID_STATUSES = frozenset({"COMPLETED", "PENDING", "CANCELLED", "REVERSED", "REFUNDED"})
```
Save, then:

▶ RUN
```bash
pytest -k refunded -v
```
✅ EXPECT: `PASSED`

---

### Step 6 – Keep Snowflake in sync

▶ RUN
```bash
grep -n "'REVERSED'" sql/10_process_redemptions.sql
code sql/10_process_redemptions.sql
```
In the `INVALID_STATUS` rule, add `'REFUNDED'` to the list:
```sql
'COMPLETED',
'PENDING',
'CANCELLED',
'REVERSED',
'REFUNDED'
```
💬 SAY: "Python and Snowflake must follow the same rule."

---

### Step 7 – Full safety net

▶ RUN
```bash
pytest && ruff check . && ruff format --check .
```
✅ EXPECT: `83 passed` (82 + my new test) · `All checks passed!`

💬 SAY: "My test passes and nothing else broke."

---

### Step 8 – AFTER: run again with the same Day 3 file

▶ RUN
```bash
rm -rf /tmp/after
python -m skypoints run --input /tmp/demo_input --output /tmp/after > /dev/null
grep -E "INVALID_STATUS|rejected transactions|Reconciled" /tmp/after/dq/run_report.md
grep RX10091 /tmp/after/redemptions/redemptions_flat.csv
```
✅ EXPECT:
- no `INVALID_STATUS` line
- `- rejected transactions: 1` (only the −50 miles one)
- `**Reconciled** | **YES**`
- RX10091 now shows `REFUNDED`

💬 SAY: "Same input, new result: the refund is accepted and RX10091 is now REFUNDED, because the latest feed wins."

---

### Step 9 (optional, if time) – Prove it in Snowflake

▶ RUN
```bash
snow stage copy /tmp/demo_input/SKYPOINTS_REDEMPTIONS_20240117_020000.json \
  "@SKYPOINTS.RAW.STG_SKYPOINTS_INBOUND/redemptions/" -c skypoints --overwrite

make snowflake-run > /tmp/sf_run2.log 2>&1
grep -E "LOADED" /tmp/sf_run2.log
grep -c "| PASS" /tmp/sf_run2.log
```
✅ EXPECT: the Day 3 file shows `LOADED` (only the new file) · `13`

In Snowsight:
```sql
SELECT txn_id, status, feed_date FROM SKYPOINTS.CORE.REDEMPTION_TXN ORDER BY txn_id;
```
✅ EXPECT: `RX10091 | REFUNDED | 2024-01-17`

💬 SAY: "Snowflake loaded only the new file, accepted the refund, updated RX10091, and all 13 assertions still pass."

---

### Step 10 – Review and commit

▶ RUN
```bash
git status
git diff
git add tests/test_redemptions.py src/skypoints/redemptions.py sql/10_process_redemptions.sql
git commit -m "feat: accept REFUNDED redemption status"
```
💬 SAY: "In a real team I'd push this and open a PR, and CI would run the same checks automatically."

---

## Clean up after the interview

```bash
git switch main
git branch -D feat/refunded-status
rm -rf /tmp/demo1 /tmp/demo_input /tmp/before /tmp/after
```

---

## If something goes wrong

| Problem | Fix |
|---|---|
| `snow: command not found` | `export PATH="$HOME/.local/share/snowflake-cli/bin:$PATH"` |
| `(.venv)` missing | `source .venv/bin/activate` |
| Typo broke a file | `git restore <file>`, then redo the step |
| Want to undo everything | `git restore .` |
| Test fails unexpectedly | read the last lines: "expected X, got Y" |
