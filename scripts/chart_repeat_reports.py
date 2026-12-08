import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd
from sqlalchemy import text

from db import get_engine

# Share of service request cases with two or more linked interactions, by opening year.
# Second line leaves out form-named types (type name contains "vof"), because one form
# type (TIPP Form_vof) has a second interaction on about 92% of its cases.
QUERY = text("""
    SELECT extract(year FROM s.opened_at)::int AS yr,
           100.0 * count(*) FILTER (WHERE c.interactions >= 2) / count(*) AS all_types,
           100.0 * count(*) FILTER (WHERE c.interactions >= 2 AND s.type NOT ILIKE '%vof%')
                 / NULLIF(count(*) FILTER (WHERE s.type NOT ILIKE '%vof%'), 0) AS excl_forms
    FROM clean.service_requests s
    JOIN analytics.case_interaction_counts c USING (case_id)
    WHERE s.opened_at >= '2009-01-01' AND s.opened_at < '2026-01-01'
    GROUP BY 1
    ORDER BY 1
""")

with get_engine().connect() as conn:
    df = pd.read_sql(QUERY, conn)

for col in ("all_types", "excl_forms"):
    df[col] = df[col].astype(float)

BLUE, GREEN = "#2b6cb0", "#2f855a"

fig, ax = plt.subplots(figsize=(10, 5.5))
ax.axvspan(2015.5, 2020.5, color="#edf2f7")
ax.axvline(2022, color="gray", linestyle="--", linewidth=1)
ax.plot(df["yr"], df["all_types"], color=BLUE, linewidth=2.2, label="All service request types")
ax.plot(df["yr"], df["excl_forms"], color=GREEN, linewidth=2.2, label='Excluding form-named types ("vof")')

ax.text(2018, 8.6, "2016-2020: the Self Service\nchannel supplies most of the\nextra interactions", ha="center",
        va="top", fontsize=9, color="#4a5568")
ax.text(2022.2, 8.6, "2022: many request\ntype names changed", ha="left", va="top", fontsize=9, color="gray")

last = df[df["yr"] == 2025].iloc[0]
ax.annotate("2025: one form type\n(TIPP) accounts for\nabout two-thirds of\nrepeat cases (estimate)",
            xy=(2025, last["all_types"]), xytext=(2022.35, 3.9), fontsize=8.5, color=BLUE,
            arrowprops=dict(arrowstyle="->", color=BLUE))

ax.set_ylim(0, 9)
ax.set_xlim(2008.6, 2026.4)
ax.set_xticks(range(2009, 2026, 2))
ax.set_ylabel("% of cases with 2 or more linked interactions")
ax.legend(loc="upper left", frameon=False)
ax.set_title("Repeat contacts on a case, by year opened, 2009-2025", fontsize=13)
fig.text(0.01, 0.01,
         "An interaction linked to a case may be a different resident or a follow-up; the data does not say which. "
         "Source: City of Winnipeg 311 open data, snapshot 2026-11-25.",
         fontsize=8, color="gray", wrap=True)
fig.tight_layout(rect=(0, 0.04, 1, 1))
fig.savefig("charts/repeat_reports_by_year.png", dpi=200)
print("saved charts/repeat_reports_by_year.png")
