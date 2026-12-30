import sqlite3

from flask import Blueprint, flash, redirect, render_template, request, url_for

from .db import get_db

bp = Blueprint("members", __name__, url_prefix="/members")


def all_members():
    return get_db().execute(
        """SELECT m.*, (SELECT COUNT(*) FROM loans l
                        WHERE l.member_id = m.id AND l.returned_on IS NULL) AS active_loans
           FROM members m ORDER BY m.name""").fetchall()


@bp.get("/")
def index():
    return render_template("members.html", members=all_members())


@bp.post("/")
def create():
    name = request.form.get("name", "").strip()
    email = request.form.get("email", "").strip().lower()
    if not name or "@" not in email:
        flash("A name and a valid email are required.", "error")
    else:
        try:
            get_db().execute("INSERT INTO members (name, email) VALUES (?, ?)", (name, email))
            get_db().commit()
            flash(f"Registered {name}.", "ok")
        except sqlite3.IntegrityError:
            flash("That email is already registered.", "error")
    return redirect(url_for("members.index"))
