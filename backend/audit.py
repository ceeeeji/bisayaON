"""Allow-listed audit events; never store request bodies or credentials."""
import logging
from functools import wraps
from inspect import signature
from fastapi import HTTPException
from sqlalchemy.exc import SQLAlchemyError
from models import ActivityLog

logger = logging.getLogger(__name__)


def add_event(db, event, *, actor=None, target=None, status="success", description=None):
    db.add(ActivityLog(actor_user_id=actor, target_user_id=target,
                       activity_type=event, status=status, description=description))


def identify_actor(db, user):
    db.info["audit_actor"] = user.id if user is not None else None


def identify_target(db, user):
    db.info["audit_target"] = user.id if user is not None else None


def identify_event(db, event):
    db.info["audit_event"] = event


def _clear(db):
    for key in ("audit_actor", "audit_target", "audit_event"):
        db.info.pop(key, None)


def audit_failures(event):
    """Record handled endpoint failures after releasing any transaction/locks.

    OTP attempt counters already committed by the original handler are preserved.
    Invalid request schemas and dependency failures are not endpoint audit events.
    """
    def decorate(fn):
        sig = signature(fn)
        @wraps(fn)
        def wrapped(*args, **kwargs):
            db = sig.bind(*args, **kwargs).arguments["db"]
            _clear(db)
            try:
                return fn(*args, **kwargs)
            except HTTPException as exc:
                actor = db.info.get("audit_actor")
                target = db.info.get("audit_target", actor)
                actual_event = db.info.get("audit_event", event)
                db.rollback()
                try:
                    add_event(db, actual_event, actor=actor, target=target,
                              status="failed", description=f"Request rejected (HTTP {exc.status_code}).")
                    db.commit()
                except SQLAlchemyError:
                    db.rollback()
                    logger.error("Could not persist an audit failure event.")
                raise
            finally:
                _clear(db)
        return wrapped
    return decorate
