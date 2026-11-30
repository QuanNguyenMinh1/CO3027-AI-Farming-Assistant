from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.orm import declarative_base


DATABASE_URL = (
    # "postgresql://admin:admin123@127.0.0.1:5432/smartfarm"
    "postgresql://admin:admin123@host.docker.internal:5432/smartfarm"
)

engine = create_engine(DATABASE_URL)

SessionLocal = sessionmaker(
    autoflush=False,
    autocommit=False,
    bind=engine
)

Base = declarative_base()