"""Regression: sync engines must use the installed psycopg2 driver.

SQLAlchemy 2.1 made psycopg (v3) the default for postgresql:// URLs; the image
only ships psycopg2, so every Celery job crashed for 6 days (Nov 2026).
create_engine() imports the DBAPI immediately, so this fails fast if it breaks.
"""
import os
import unittest
from unittest import mock

from sqlalchemy import create_engine

from backend.app.config import Settings


class SyncDriverTest(unittest.TestCase):
    def test_plain_postgres_url_is_pinned_to_psycopg2(self):
        with mock.patch.dict(os.environ, {"DATABASE_URL_SYNC": "postgresql://u:p@db:5432/x"}):
            self.assertTrue(Settings().DATABASE_URL_SYNC.startswith("postgresql+psycopg2://"))

    def test_sync_engine_driver_is_installed(self):
        engine = create_engine(Settings().DATABASE_URL_SYNC)
        self.assertEqual(engine.dialect.driver, "psycopg2")
        engine.dispose()


if __name__ == "__main__":
    unittest.main()
