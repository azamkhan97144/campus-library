import os
import sqlite3

from flask import current_app, g

SCHEMA = """
CREATE TABLE IF NOT EXISTS books (
    id INTEGER PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL,
    isbn TEXT NOT NULL UNIQUE, copies INTEGER NOT NULL CHECK (copies > 0));
CREATE TABLE IF NOT EXISTS members (
    id INTEGER PRIMARY KEY, name TEXT NOT NULL, email TEXT NOT NULL UNIQUE);
CREATE TABLE IF NOT EXISTS loans (
    id INTEGER PRIMARY KEY,
    book_id INTEGER NOT NULL REFERENCES books(id),
    member_id INTEGER NOT NULL REFERENCES members(id),
    borrowed_on TEXT NOT NULL, due_on TEXT NOT NULL, returned_on TEXT);
"""
DEMO_BOOKS = [
    ("Clean Code", "Robert C. Martin", "9780132350884", 3),
    ("The Phoenix Project", "Gene Kim", "9780988262591", 2),
    ("Continuous Delivery", "Jez Humble", "9780321601919", 1),
]
DEMO_MEMBERS = [("Demo Student", "student@example.com"), ("Demo Teacher", "teacher@example.com")]


def get_db():
    if "db" not in g:
        g.db = sqlite3.connect(current_app.config["DATABASE"], timeout=10)
        g.db.row_factory = sqlite3.Row
        g.db.execute("PRAGMA foreign_keys = ON")
    return g.db


def close_db(_exc=None):
    connection = g.pop("db", None)
    if connection is not None:
        connection.close()


def init_app(app):
    app.teardown_appcontext(close_db)
    folder = os.path.dirname(app.config["DATABASE"])
    if folder:
        os.makedirs(folder, exist_ok=True)
    with app.app_context():
        db = get_db()
        db.executescript(SCHEMA)
        if app.config["SEED_DEMO_DATA"]:
            # OR IGNORE keeps this safe when several workers start together.
            db.executemany(
                "INSERT OR IGNORE INTO books (title, author, isbn, copies) VALUES (?, ?, ?, ?)", DEMO_BOOKS)
            db.executemany("INSERT OR IGNORE INTO members (name, email) VALUES (?, ?)", DEMO_MEMBERS)
        db.commit()
