import sqlite3

from flask import Blueprint, flash, redirect, render_template, request, url_for

from .db import get_db

bp = Blueprint("books", __name__, url_prefix="/books")

WITH_AVAILABILITY = """
SELECT b.*, b.copies - (SELECT COUNT(*) FROM loans l
                        WHERE l.book_id = b.id AND l.returned_on IS NULL) AS available
FROM books b
"""


def search_books(term=""):
    like = f"%{term}%"
    return get_db().execute(
        WITH_AVAILABILITY + " WHERE b.title LIKE ? OR b.author LIKE ? OR b.isbn LIKE ? ORDER BY b.title",
        (like, like, like)).fetchall()


def get_book(book_id):
    return get_db().execute(WITH_AVAILABILITY + " WHERE b.id = ?", (book_id,)).fetchone()


@bp.get("/")
def index():
    term = request.args.get("q", "").strip()
    return render_template("books.html", books=search_books(term), term=term)


@bp.post("/")
def create():
    title, author, isbn = (request.form.get(k, "").strip() for k in ("title", "author", "isbn"))
    copies = request.form.get("copies", type=int) or 0
    if not (title and author and isbn) or copies < 1:
        flash("Title, author, ISBN and at least one copy are required.", "error")
    else:
        try:
            get_db().execute("INSERT INTO books (title, author, isbn, copies) VALUES (?, ?, ?, ?)",
                             (title, author, isbn, copies))
            get_db().commit()
            flash(f"Added “{title}”.", "ok")
        except sqlite3.IntegrityError:
            flash("A book with that ISBN already exists.", "error")
    return redirect(url_for("books.index"))
