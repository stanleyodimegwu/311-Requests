import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd
from sqlalchemy import text

from db import get_engine

DEPTS = [
    "Water and Waste", "Public Works", "Transit - Winnipeg Transit",
    "Community Services", "Parking Authority", "Assessment and Taxation",
    "Animal Services Agency",
]

# (year, label, which side of the dotted line the label sits on). The markers show
# when a new request type or form begins; they do not claim to explain the change.
MARKERS = {
    "Water and Waste": (2012, "2012: bulky pick-up and\ncarts types begin", "right"),
    "Parking Authority": (2013, "2013: Parking Infraction\nReport begins", "right"),
    "Transit - Winnipeg Transit": (2025, "2025: transit network\nfeedback forms begin", "left"),
    "Assessment and Taxation": (2025, "2025: tax credit\nforms begin", "left"),
}
ORANGE = "#c05621"

with get_engine().connect() as conn:
    df = pd.read_sql(
        text("SELECT yr, reason, cases FROM analytics.yearly_requests_by_department"), conn
    )

df["cases"] = df["cases"].astype(float)
pivot = df.pivot(index="yr", columns="reason", values="cases")

fig, axes = plt.subplots(2, 4, figsize=(14, 6.5), sharex=True)
for ax, d in zip(axes.flat, DEPTS):
    ax.plot(pivot.index, pivot[d] / 1000, color="#2b6cb0", linewidth=2)
    ax.axvline(2022, color="gray", linestyle="--", linewidth=1)
    ax.set_title(d, fontsize=10)
    ax.set_ylim(bottom=0)
    ax.set_ylabel("cases (thousands)", fontsize=8)
    ax.set_xticks([2010, 2015, 2020, 2025])
    ax.tick_params(labelsize=8, labelbottom=True)
    if d in MARKERS:
        year, label, side = MARKERS[d]
        ax.axvline(year, color=ORANGE, linestyle=":", linewidth=1.3)
        offset = 0.3 if side == "right" else -0.3
        ax.text(year + offset, 0.03, label,
                transform=ax.get_xaxis_transform(),   # x in years, y as a fraction of the panel
                ha="left" if side == "right" else "right",
                va="bottom", fontsize=8, color=ORANGE,
                bbox=dict(facecolor="white", edgecolor="none", pad=1.5))  # keeps the 2022 line from striking through the text

note = axes.flat[7]
note.axis("off")
note.text(0, 1,
          "Gray dashed line: 2022, when many\nrequest type names changed.\n\n"
          "Orange dotted line: a new request\ntype or form begins.\n\n"
          "Each panel has its own scale.\n\n"
          "Many of the changes are steps that\ncoincide with new request types,\nforms, or policy events,\nnot steady trends.",
          transform=note.transAxes, va="top", fontsize=9)

fig.suptitle("Service request cases by department, 2009-2025", fontsize=13)
fig.text(0.01, 0.01,
         "Source: City of Winnipeg 311 open data, snapshot 2026-11-25. Cases, not interactions.",
         fontsize=8, color="gray")
fig.tight_layout(rect=(0, 0.03, 1, 0.95))
fig.savefig("charts/growth_by_department.png", dpi=200)
print("saved charts/growth_by_department.png")
