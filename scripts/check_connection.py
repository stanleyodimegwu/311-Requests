import os
from dotenv import load_dotenv
from sqlalchemy import create_engine, text
from sqlalchemy.engine import URL

load_dotenv()  # reads the .env file in the project root

url = URL.create(
    "postgresql+psycopg",
    username=os.environ["PGUSER"],
    password=os.getenv("PGPASSWORD"),   # None if not set
    host=os.environ["PGHOST"],
    port=int(os.environ["PGPORT"]),
    database=os.environ["PGDATABASE"],
)
engine = create_engine(url)

with engine.connect() as conn:
    count = conn.execute(text("SELECT count(*) FROM clean.service_requests")).scalar()
print(f"clean.service_requests has {count:,} rows")
