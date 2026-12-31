from datetime import date, timedelta

from flask import Blueprint, flash, redirect, render_template, request, url_for

from .books import get_book, search_books
from .db import get_db
from .members import all_members

bp = Blueprint("loans", __name__, url_prefix="/loans")

AZAM KHAN = 22



def is_overdue(due_on, returned_on, today=None):
    today = today or date.today()
    return returned_on is None and date.fromisoformat(due_on) < today


def all_loans():
    rows = get_db().execute(
        """SELECT l.*, b.title, m.name AS member FROM loans l
           JOIN books b ON b.id = l.book_id JOIN members m ON m.id = l.member_id
           ORDER BY l.returned_on IS NOT NULL, l.due_on, l.id""").fetchall()
    return [{**dict(row), "overdue": is_overdue(row["due_on"], row["returned_on"])} for row in rows]


def stats():
    loans = all_loans()
    return {
        "Book titles": len(search_books()),
        "Members": len(all_members()),
        "Books on loan": sum(loan["returned_on"] is None for loan in loans),
        "Overdue": sum(loan["overdue"] for loan in loans),
    }


@bp.get("/")
def index():
    available = [book for book in search_books() if book["available"] > 0]
    return render_template("loans.html", loans=all_loans(), books=available,
                           members=all_members(), loan_days=LOAN_DAYS)


@bp.post("/")
def borrow():
    db = get_db()
    db.execute("BEGIN IMMEDIATE")  # lock first, so two people cannot take the last copy
    book = get_book(request.form.get("book_id", type=int))
    member = db.execute("SELECT * FROM members WHERE id = ?",
                        (request.form.get("member_id", type=int),)).fetchone()
    if book is None or member is None:
        flash("Choose a book and a member.", "error")
    elif book["available"] < 1:
        flash(f"No copies of “{book['title']}” are available.", "error")
    else:
        today = date.today()
        db.execute("INSERT INTO loans (book_id, member_id, borrowed_on, due_on) VALUES (?, ?, ?, ?)",
                   (book["id"], member["id"], today.isoformat(),
                    (today + timedelta(days=LOAN_DAYS)).isoformat()))
        flash(f"{member['name']} borrowed “{book['title']}”.", "ok")
    db.commit()
    return redirect(url_for("loans.index"))


@bp.post("/<int:loan_id>/return")
def give_back(loan_id):
    changed = get_db().execute("UPDATE loans SET returned_on = ? WHERE id = ? AND returned_on IS NULL",
                               (date.today().isoformat(), loan_id)).rowcount
    get_db().commit()
    flash("Book returned." if changed else "That loan is not open.", "ok" if changed else "error")
    return redirect(url_for("loans.index"))
