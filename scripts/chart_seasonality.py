import matplotlib
matplotlib.use("Agg")  # save to a file instead of opening a window
import matplotlib.pyplot as plt
import pandas as pd
from sqlalchemy import bindparam, text

from db import get_engine

TYPES = [
    "Snow Removal Street Priority 3 Reg",
    "Frozen Catch Basin Priority 3 Reg",
    "Boulevard Mowing Request",
    "Tax Notice - Property",
]
MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

query = text("""
    SELECT type, extract(month FROM month_start)::int AS mon, sum(cases) AS cases
    FROM analytics.monthly_requests_by_type
    WHERE month_start >= '2009-01-01' AND month_start < '2026-01-01'
      AND type IN :types
    GROUP BY 1, 2
""").bindparams(bindparam("types", expanding=True))

with get_engine().connect() as conn:
    df = pd.read_sql(query, conn, params={"types": TYPES})

missing = set(TYPES) - set(df["type"])
if missing:
    print("Types not found:", missing)

# share of each type's cases that fall in each calendar month
df["cases"] = df["cases"].astype(float)
df["pct"] = 100 * df["cases"] / df.groupby("type")["cases"].transform("sum")
pivot = df.pivot(index="mon", columns="type", values="pct").reindex(range(1, 13)).fillna(0)

fig, axes = plt.subplots(2, 2, figsize=(11, 7), sharey=True)
for ax, t in zip(axes.flat, TYPES):
    if t in pivot.columns:
        ax.bar(range(1, 13), pivot[t], color="#2b6cb0")
    ax.axhline(100 / 12, color="gray", linestyle="--", linewidth=1)  # flat share
    ax.set_title(t, fontsize=10)
    ax.set_xticks(range(1, 13))
    ax.set_xticklabels(MONTHS, fontsize=8)
    ax.set_ylabel("% of type's cases")

fig.suptitle("Share of each request type's cases by month, 2009-2025", fontsize=13)
fig.text(0.01, 0.01,
         "Dashed line = flat share (8.3% a month). Source: City of Winnipeg 311 open data, "
         "snapshot 2026-11-25. February is a shorter month.",
         fontsize=8, color="gray")
fig.tight_layout(rect=(0, 0.03, 1, 0.96))
fig.savefig("charts/seasonality_types.png", dpi=200)
print("saved charts/seasonality_types.png")
