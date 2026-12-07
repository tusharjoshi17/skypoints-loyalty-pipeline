# SkyPoints Loyalty Pipeline – Demo Script

> **Tushar Joshi** · Incubyte Data Craftsperson Assessment
> Repo: `github.com/tusharjoshi17/skypoints-loyalty-pipeline`

---

## ⏱️ Agenda (60 minutes)

| Time | Section | Screen |
|---|---|---|
| 0 – 3 | 1. Introduction | — |
| 3 – 8 | 2. Problem statement | `data/input/` files |
| 8 – 13 | 3. My approach & architecture | README |
| 13 – 18 | 4. Tools I used | — |
| 18 – 25 | 5. Code walkthrough (files) | VS Code |
| 25 – 30 | 6. Quality: tests, Ruff, Makefile, CI | Terminal + GitHub |
| 30 – 38 | 7. Snowflake walkthrough | Snowsight |
| 38 – 48 | 8. **LIVE CHANGE** (test-first) | Terminal |
| 48 – 52 | 9. Bugs I found & what I learned | — |
| 52 – 60 | 10. Improvements + Questions | — |


---

## ✅  (10 min checklist)

```bash
cd /workspaces/skypoints-loyalty-pipeline
source .venv/bin/activate
export PATH="$HOME/.local/share/snowflake-cli/bin:$PATH"
git switch main && git pull
git status                          # must say: working tree clean
snow connection test -c skypoints   # must say: Status OK
pytest -q                           # must say: 82 passed
```

- [ ] Snowsight open, worksheet with `99_demo_walkthrough.sql` pasted
- [ ] GitHub repo open (README, Pull requests, Actions tabs)
- [ ] VS Code: terminal font bigger (`Ctrl` + `+`), unrelated tabs closed
- [ ] This file open on a second screen / side panel

---


---

# 2. Problem Statement (3–8 min)

> "SkyPoints is an airline loyalty program. Every day it sends **two feeds**."

| Feed | Format | Example |
|---|---|---|
| **Members** | Pipe-delimited text. `\|H\|` = header line, `\|D\|` = data line | `\|D\|Ravi\|223458\|20101012\|20121013\|SLV\|Sam\|TN\|IND\|03051985\|A` |
| **Redemptions** | Nested JSON from a partner airline | one member → a **list** of transactions |

**What was asked (6 deliverables):**
1. DDL for landing, staging and country tables
2. Derive **Age** and **Stale_Member** (no flight for > 90 days)
3. Split members into **country tables** — **latest record wins** if a member moves country
4. **Flatten JSON** redemptions and join them to members
5. **Data validations**
6. A **live demo**

**🖥️ SHOW** – open the two member files side by side:

```bash
cat data/input/SKYPOINTS_MEMBERS_20240115_013000.txt
cat data/input/SKYPOINTS_MEMBERS_20240116_013000.txt
```

> "The first thing I noticed: **the headers are different**. Day 1 has **no Post_Code**, Day 2 has it.
> If I read columns by position, the date of birth `03051985` would silently land in Post_Code — no error, just wrong data.
> That one finding shaped my whole design. I wrote all my findings in `docs/analysis.md` **before writing any code**."

**The characters in my test data** (I extended the brief's sample with a second day to cover every rule):

| Who | What happens | What it proves |
|---|---|---|
| **Ravi** 223458 | India on day 1 → USA on day 2 | Country move |
| **Priya** 223460 | Appears twice in one file (Silver, then Gold) | Latest record wins |
| **Liam** | No member ID | Rejected (ERROR) |
| **Omar** | Month 13 date + unknown country UAE | Rejected (ERROR) |
| **Sara** | Too few columns | Rejected (ERROR) |
| **RX20002** | −50 miles | Bad transaction rejected, sibling kept |
| **RX10092** | PENDING day 1 → COMPLETED day 2 | Latest transaction state |

---

# 3. Approach & Architecture (8–13 min)

**🖥️ SHOW** – README architecture diagram.

```text
Files ─► STAGE ─► RAW ─► STAGING ─► CORE ─► Country tables
                            │
                            ▼
                          AUDIT          (CONFIG = reference rules)
```

| Layer | In one line | Example |
|---|---|---|
| **STAGE** | Waiting room for files | uploaded `.txt` and `.json` |
| **RAW** | Exact copy of what arrived, never changed | one file line = one row |
| **STAGING** | Cleaned, typed, validated, Age & Stale added | `03051985` → `1985-03-05` |
| **CORE** | Only trusted data | `MEMBER_CURRENT`, `TABLE_USA` … |
| **AUDIT** | Explains *why* | "Liam rejected: missing ID" |
| **CONFIG** | Rules stored as data | `AU → AUS`, tiers `PLT/GLD/SLV` |

> "Think of an airport: the stage is the luggage belt, RAW is the X-ray photo, STAGING is security, CORE is the boarding gate, and AUDIT is the incident log."

**My 5 key design decisions:**

1. **Map columns by header name**, not position → handles the missing Post_Code safely.
2. **Age & Stale use the file's date, not today** → re-running an old file gives the same answer.
3. **Member ID is the key, not Member Name** → names repeat (two "Priya"s).
4. **"Latest" = file date → extract time → row number** → there's no change timestamp, and a member can move without flying.
5. **`MEMBER_CURRENT` is the single source of truth** → country tables are built from it, so a member can never be in two countries.

**ERROR vs WARNING**
- **ERROR** → record is blocked from CORE (missing ID, invalid date, unknown country)
- **WARNING** → record is loaded but the issue is logged (unknown tier `XYZ`, short ID)

**Two implementations, same rules**
- **Python** → fast, tested reference implementation (runs locally in seconds)
- **Snowflake SQL** → the real warehouse pipeline

---

# 4. Tools I Used (13–18 min)

| Tool | Why |
|---|---|
| **GitHub Codespaces** | Cloud dev environment (VS Code in the browser) |
| **Python 3.11+** (developed on 3.14) | Reference pipeline |
| **pytest** | Automated tests (82) |
| **Ruff** | Linter + formatter = clean, consistent code |
| **Makefile** | Short commands (`make run`, `make test`) |
| **Snowflake** | Cloud data warehouse |
| **Snowflake CLI (`snow`)** | Run SQL and upload files from the terminal |
| **RSA key-pair auth** | Secure login, no passwords in code |
| **Git + GitHub** | Version control, 13 Pull Requests |
| **GitHub Actions** | CI – runs lint + tests on every PR |
| **openpyxl** | Read the AUS `.xlsx` extract |
| **AI (Copilot)** | Drafting & explaining — I verified everything by running it |

**How Codespaces talks to Snowflake:**

```text
sql/*.sql        ── snow sql -f ──►       creates tables in Snowflake
data/input/*     ── snow stage copy ──►   uploads files to the stage
COPY INTO        ───────────────────►     stage → RAW tables
```

> "Private key and connection config live **outside the repo** — nothing secret is committed."

---

# 5. Code Walkthrough (18–25 min)

**🖥️ SHOW** – VS Code Explorer.

```text
skypoints-loyalty-pipeline/
├── src/skypoints/      ← Python pipeline
├── tests/              ← 82 tests
├── sql/                ← Snowflake scripts 00 → 11
├── data/input/         ← sample feeds + country extracts
├── docs/               ← analysis, architecture, decisions
├── .github/workflows/  ← CI
├── Makefile            ← shortcuts
└── pyproject.toml      ← dependencies + tool settings
```

### Python files (in the order data flows)

| File | What it does |
|---|---|
| `layout.py` | The 11-column contract + rules (`STALE_MEMBER_THRESHOLD_DAYS = 90`, valid tiers) |
| `models.py` | Shapes of records: raw → staged → DQ issue |
| `file_naming.py` | Reads the business date from the file name (`..._20240115_...`) |
| `parser.py` | Reads the file line by line, maps values **by header name** |
| `countries.py` | `AU → AUS → TABLE_AUSTRALIA` |
| `validations.py` | All data-quality rules |
| `staging.py` | Converts types, calculates **Age** and **Stale** |
| `routing.py` | Latest record wins + country moves |
| `redemptions.py` | Flattens and validates JSON |
| `pipeline.py` | Connects everything, writes the report |
| `sources/country_extracts.py` | Adapters for the AUS/USA/IND files |

**🖥️ SHOW** `src/skypoints/staging.py` → `calculate_age`

```python
had_birthday = (as_of.month, as_of.day) >= (dob.month, dob.day)
return as_of.year - dob.year - (0 if had_birthday else 1)
```
> "If the birthday hasn't happened yet this year, subtract one. Elena, born 5 March 1985, is **38** on 15 January 2024."

**🖥️ SHOW** `is_stale_member`
> "Stale means **more than** 90 days since the last flight. Exactly 90 is not stale. If a member never flew, I use their enrollment date."

### SQL files (run order)

| File | What it does |
|---|---|
| `00` – `05` | Create database, 5 schemas, warehouse, config, stage, tables, streams |
| `06_load_raw` | `COPY INTO` files → RAW |
| `07_stage_members` | Split lines by header, convert dates, Age, Stale |
| `08_validate_members` | Data-quality checks → `AUDIT.DQ_ISSUES` |
| `09_publish_members` | Latest record wins, country tables |
| `10_process_redemptions` | JSON flatten + validation |
| `11_assertions` | 13 PASS/FAIL checks |

---

# 6. Quality: Tests, Ruff, Makefile, CI (25–30 min)

**🖥️ SHOW** – Makefile

```makefile
install:  pip install -e ".[dev]"
test:     pytest
lint:     ruff check .
run:      python -m skypoints run --input data/input --output data/output
profile:  python -m skypoints profile-extracts ...
snowflake-deploy / snowflake-run / snowflake-assert
```
> "The Makefile gives everyone the same short commands — a reviewer doesn't need to remember long ones."

**🖥️ RUN**

```bash
pytest
```
✅ Expected: **`82 passed`**

```bash
ruff check . && ruff format --check .
```
✅ Expected: **`All checks passed!`**

**🖥️ RUN** – the Python pipeline from a fresh folder:

```bash
rm -rf /tmp/demo
python -m skypoints run --input data/input --output /tmp/demo
```
✅ Point at:
- **Reconciled: YES** → every input row is accounted for
- **member 223458 moved IND → USA**
- The data-quality table

**🖥️ SHOW** – GitHub → **Actions** tab (green ticks) and **Pull requests** (13 merged)

> "Every PR runs CI: install, Ruff, pytest, the pipeline, and a reconciliation check. I built the project in **13 small PRs** — one idea each — so each step is easy to review and `main` always works."

**Commit story:** analysis → data contract → file date → parser → validations & staging → routing → JSON → end-to-end pipeline → country adapters → Snowflake DDL → Snowflake pipeline → CI → docs.

---

# 7. Snowflake Walkthrough (30–38 min)

**🖥️ SWITCH** to Snowsight → worksheet. Run one block at a time (`Ctrl + Enter`).

```sql
USE WAREHOUSE SKYPOINTS_ETL_WH;
USE DATABASE SKYPOINTS;
```

**a) RAW – exactly what arrived**
```sql
SELECT source_file, file_row_number, raw_line
FROM RAW.MEMBER_LANDING ORDER BY 1, 2;
```
> "14 rows: 2 headers + 12 data lines, with file name and row number for lineage."

**b) STAGING – Age and Stale**
```sql
SELECT member_name, dob, business_date, age,
       last_flight_date, days_since_last_flight, is_stale_member
FROM STAGING.MEMBER_STG ORDER BY source_file, file_row_number;
```

**c) Data quality**
```sql
SELECT severity, rule_code, COUNT(*) AS issues
FROM AUDIT.DQ_ISSUES GROUP BY 1, 2 ORDER BY 1, 2;
```
> "ERRORs never reach CORE. WARNINGs are loaded but logged."

**d) Latest record wins**
```sql
SELECT member_id, member_name, tier_code, business_date, file_row_number,
       ROW_NUMBER() OVER (
           PARTITION BY member_id
           ORDER BY business_date DESC, extract_ts DESC, file_row_number DESC
       ) AS recency_rank
FROM STAGING.MEMBER_STG
WHERE member_id IN ('223458', '223460')
ORDER BY member_id, recency_rank;
```
> "`PARTITION BY` = one group per member. `ORDER BY` = newest first. Rank 1 wins — I keep it with `QUALIFY`."

**e) Ravi's country move**
```sql
SELECT * FROM AUDIT.MEMBER_COUNTRY_MOVES;                          -- IND → USA
SELECT COUNT(*) FROM CORE.TABLE_INDIA WHERE member_id = '223458';  -- 0
SELECT COUNT(*) FROM CORE.TABLE_USA   WHERE member_id = '223458';  -- 1
```

**f) JSON flattening**
```sql
SELECT r.payload:member_id::VARCHAR AS member_id,
       f.value:txn_id::VARCHAR      AS txn_id,
       f.value:miles_redeemed::NUMBER AS miles,
       f.value:status::VARCHAR      AS status
FROM RAW.REDEMPTION_LANDING r,
     LATERAL FLATTEN(INPUT => r.payload:redemptions) f;
```
> "`VARIANT` stores the JSON; `LATERAL FLATTEN` turns the list into one row per transaction."

```sql
SELECT txn_id, member_id, miles_redeemed, status FROM CORE.REDEMPTION_TXN ORDER BY 1;
```
> "4 trusted transactions. RX10092 is COMPLETED — the latest state. RX20002 with −50 miles is excluded."

**g) Reconciliation**
```sql
SELECT dq_status, COUNT(*) FROM STAGING.MEMBER_STG GROUP BY 1;
```
> "12 rows = 7 published + 3 rejected + 2 superseded. Nothing is lost."

**🖥️ RUN** in the terminal – the proof:
```bash
make snowflake-assert
```
✅ Expected: **13 PASS, 0 FAIL**

---

# 8. 🔴 LIVE CHANGE — Test-First (38–48 min)

> **Scenario I'll present:** *"The partner airline introduces a new redemption status: **REFUNDED**. Our pipeline must accept it."*
>
> "I'll do this the TDD way: **Red → Green → Refactor**. First a failing test, then the smallest code change, then run everything."

### Step 1 – Create a branch
```bash
git switch -c feat/refunded-status
```
> "I never change `main` directly."

### Step 2 – Find where the rule lives
```bash
grep -rn "VALID_STATUSES" src sql
```
> "The allowed statuses are in `redemptions.py`, and the same list is in the SQL file `10_process_redemptions.sql`."

### Step 3 – 🔴 RED: write the test first
Open `tests/test_redemptions.py` and add at the **bottom**:

```python
def test_refunded_status_is_accepted():
    rows, issues = flatten_redemptions([txn(status="REFUNDED")], "f.json")

    assert issues == []
    assert rows[0].status == "REFUNDED"
```

Run only this test:
```bash
pytest -k refunded -v
```
❌ Expected: **FAILED** — because REFUNDED is currently rejected as `INVALID_STATUS`.

> "Good — the test fails for the right reason. That proves the test actually checks something."

### Step 4 – 🟢 GREEN: smallest code change
Open `src/skypoints/redemptions.py` and change:

```python
VALID_STATUSES = frozenset({"COMPLETED", "PENDING", "CANCELLED", "REVERSED"})
```
to:
```python
VALID_STATUSES = frozenset({"COMPLETED", "PENDING", "CANCELLED", "REVERSED", "REFUNDED"})
```

Run the test again:
```bash
pytest -k refunded -v
```
✅ Expected: **PASSED**

### Step 5 – Keep SQL in sync
Open `sql/10_process_redemptions.sql`, find the status list in the `INVALID_STATUS` rule and the `NOT IN` list, add `'REFUNDED'`:

```sql
OR status NOT IN ('COMPLETED', 'PENDING', 'CANCELLED', 'REVERSED', 'REFUNDED')
```
> "Python and Snowflake must follow the same rule."

### Step 6 – Run the full safety net
```bash
pytest && ruff check . && ruff format --check .
```
✅ Expected: **83 passed** (82 + my new test), **All checks passed!**

```bash
rm -rf /tmp/demo && python -m skypoints run --input data/input --output /tmp/demo
```
✅ Expected: **Reconciled: YES** — nothing else broke.

### Step 7 – Review & commit
```bash
git status
git diff
git add tests/test_redemptions.py src/skypoints/redemptions.py sql/10_process_redemptions.sql
git commit -m "feat: accept REFUNDED redemption status"
```
> "In a real team I'd push this and open a PR, and CI would run the same checks automatically."

### Step 8 – Clean up after the demo
```bash
git switch main
git branch -D feat/refunded-status
```

---

### 🔁 Backup live change (if they ask for something else)

**"Change Stale from 90 days to 60 days"**
```bash
grep -rn "STALE_MEMBER_THRESHOLD_DAYS\|> 90" src tests sql
```
1. Test first in `tests/test_staging.py` → update the boundary pair:
   ```python
   ((date(2023, 11, 16), False),)  # exactly 60 days -> not stale
   ((date(2023, 11, 15), True),)  # 61 days -> stale
   ```
2. `src/skypoints/layout.py` → `STALE_MEMBER_THRESHOLD_DAYS = 60`
3. SQL: `07_stage_members.sql` and the view in `05_core.sql` → `> 90` → `> 60`
4. `pytest && ruff check .`

**"Add a new country, e.g. Germany"**
- `countries.py` → add `"DE": "DEU", "DEU": "DEU"` and `"DEU": "TABLE_GERMANY"`
- test: `("DE", "DEU")` in `tests/test_countries.py`
- SQL: add config rows (`00`), `CREATE TABLE ... TABLE_GERMANY LIKE CORE.TABLE_USA` (`05`), publish block (`09`)


**Undo anything quickly:**
```bash
git restore .        # discard all uncommitted changes
```

---

# 9. Bugs I Found & What I Learned (48–52 min)

> "I didn't trust the code just because it ran. I **re-ran everything on purpose** to test idempotency — that's how I found two real bugs."

**Bug 1 – Country move disappeared on rerun**
On the second run, Ravi's move record vanished. My SQL looked for rows with status `VALID`, but after the first run they had become `PUBLISHED`.
**Fix:** include `PUBLISHED` and `SUPERSEDED`. Re-ran twice to confirm.

**Bug 2 – Valid transaction wrongly rejected (grain bug)**
RX20001 (3000 miles, valid) was rejected because its sibling RX20002 (−50 miles) failed — they came from the same JSON object, and I matched errors per JSON row.
**Fix:** added `txn_id` to the DQ table and matched errors **per transaction**.

**Idempotency proof:** second `COPY INTO` → **0 files**, second `MERGE` → **0 rows changed**, DQ issues rebuilt, not doubled.

**How I used AI:** "AI helped me draft and understand options, but I validated everything by running tests, reruns and assertions — and that's exactly how these bugs surfaced."

---

# 10. Improvements & Closing (52–60 min)

**What I'd do next (honest):**
1. **True incremental processing** — streams exist; production Tasks would consume them.
2. **Azure ingestion** — Azure Blob → external stage → Snowpipe (my hands-on is AWS; concepts map directly).
3. **Config-driven country publishing** — generate country tables from `CONFIG.COUNTRY_ROUTING`.
4. **Least-privilege role** instead of ACCOUNTADMIN.
5. **Move thresholds and statuses into CONFIG** so rule changes need no code change.

**Closing line:**
> "To summarise: a layered, tested pipeline — 82 Python tests, CI on every PR, 13 Snowflake assertions — with data quality and idempotency verified, not assumed. Thank you — I'm happy to take any questions or make any other change you'd like to see."

**My questions for them:**
- "What does a typical client data stack look like here — Snowflake with dbt, ADF?"
- "How do teams pair and review work day to day?"
- "What would success look like for me in the first 3 months?"

---

## 🆘 Quick Rescue

| Problem | Fix |
|---|---|
| `snow: command not found` | `export PATH="$HOME/.local/share/snowflake-cli/bin:$PATH"` |
| `(.venv)` missing | `source .venv/bin/activate` |
| A test fails unexpectedly | Read the last lines → "expected X, got Y" → open that function |
| Broke something live | `git restore .` |
| Blank mind | Go back to the diagram: **RAW → STAGING → CORE, AUDIT explains why** |

## 🧠 5 lines to remember
1. **RAW keeps what arrived; STAGING validates; CORE is trusted.**
2. **Header-driven parsing stopped DOB going into Post_Code.**
3. **Latest = file date → extract time → row number.**
4. **MEMBER_CURRENT is the single source of truth.**
5. **JSON validated per transaction, not per JSON row.**
