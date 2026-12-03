"""Isolated API tests; SQLite only, no production DB, no real Gemini/SMTP calls.
Run from backend with python -m pytest ../verification/test_expansion.py -q
Requires installed backend dependencies and pytest.
"""
import sys
from pathlib import Path
from datetime import datetime, timezone
from types import SimpleNamespace
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, select, event
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'backend'))
from database import Base, get_db
from models import User, DocumentRecord, ActivityLog, TranslationRecord
from security import create_access_token
import admin, preferences, translation, auth, account

@pytest.fixture
def setup(monkeypatch):
    engine = create_engine('sqlite://', connect_args={'check_same_thread': False}, poolclass=StaticPool)
    @event.listens_for(engine, 'connect')
    def fk(dbapi, _):
        dbapi.execute('PRAGMA foreign_keys=ON')
    Base.metadata.create_all(engine)
    sessions = sessionmaker(bind=engine, expire_on_commit=False)
    now = datetime.now(timezone.utc)
    with sessions() as db:
        for id, username, role in [(1,'admin01','admin'), (2,'regular01','user'), (3,'other01','user')]:
            db.add(User(id=id, username=username, email=f'{username}@example.com', role=role,
                        password_hash=auth.password_hasher.hash('testpass123'), privacy_accepted_at=now,
                        email_verified_at=now, last_login_at=now))
        db.commit()
        db.add(DocumentRecord(id=10, owner_user_id=2, original_ocr_text='Hello', edited_ocr_text='Hello'))
        db.commit()
    def override():
        with sessions() as db: yield db
    app = FastAPI()
    for router in [admin.router, preferences.router, translation.router, auth.router, account.router]: app.include_router(router)
    app.dependency_overrides[get_db] = override
    fake = SimpleNamespace(models=SimpleNamespace(generate_content=lambda **kwargs: SimpleNamespace(text='Kumusta')))
    monkeypatch.setattr(translation, 'client', fake)
    with TestClient(app) as client:
        yield client, sessions
    engine.dispose()

def headers(user): return {'Authorization': 'Bearer ' + create_access_token(user)}

def test_preferences_default_and_isolation(setup):
    c,_ = setup
    assert c.get('/api/account/settings', headers=headers(2)).json()['dark_mode'] is False
    r=c.patch('/api/account/settings', headers=headers(2), json={'dark_mode':True,'default_translation_direction':'en_to_ceb'})
    assert r.status_code == 200, r.text
    assert r.json()['dark_mode'] is True
    assert c.patch('/api/account/settings', headers=headers(2), json={'show_document_history':False}).json()['dark_mode'] is True
    assert c.get('/api/account/settings', headers=headers(3)).json()['dark_mode'] is False
    assert c.patch('/api/account/settings', headers=headers(2), json={'user_id':3}).status_code == 422
    assert c.patch('/api/account/settings', headers=headers(2), json={'dark_mode':None}).status_code == 422

def test_admin_authorization_and_atomic_log(setup):
    c,sessions=setup
    assert c.get('/api/admin/users').status_code == 401
    assert c.get('/api/admin/users',headers=headers(2)).status_code == 403
    assert c.get('/api/admin/activity-logs',headers=headers(2)).status_code == 403
    r=c.get('/api/admin/users?search=regular&active=true&verified=true',headers=headers(1))
    assert [u['id'] for u in r.json()]==[2]
    assert 'password_hash' not in r.json()[0]
    assert c.patch('/api/admin/users/1/status',headers=headers(1),json={'is_active':False}).status_code==403
    assert c.patch('/api/admin/users/2/status',headers=headers(1),json={'is_active':False}).status_code==200
    assert c.get('/api/account/settings',headers=headers(2)).status_code==403
    assert c.patch('/api/admin/users/2/status',headers=headers(1),json={'is_active':True}).status_code==200
    logs=c.get('/api/admin/activity-logs?activity_type=account_deactivation&status=success&search=regular',headers=headers(1)).json()
    assert len(logs)==1 and logs[0]['actor_user_id']==1 and logs[0]['target_user_id']==2
    assert c.delete('/api/admin/activity-logs/1',headers=headers(1)).status_code in (404,405)
    with sessions() as db: assert db.get(User,2).is_active is True

def test_optional_translation_and_ownership(setup):
    c,sessions=setup
    data={'text':'Hello','source_language':'en','target_language':'ceb'}
    assert c.post('/api/translations',headers=headers(2),json=data).status_code==200
    assert c.get('/api/translations/history',headers=headers(2)).json()==[]
    assert c.post('/api/translations',headers=headers(3),json={**data,'save_history':True,'document_id':10}).status_code==404
    assert c.post('/api/translations',headers=headers(2),json={**data,'save_history':True,'document_id':10}).status_code==200
    assert c.post('/api/translations',headers=headers(2),json={**data,'save_history':True}).status_code==200
    rows=c.get('/api/translations/history',headers=headers(2)).json(); assert len(rows)==2
    linked=next(x for x in rows if x['document_id']==10)
    assert c.get('/api/translations/history',headers=headers(3)).json()==[]
    assert c.delete(f"/api/translations/history/{linked['id']}",headers=headers(3)).status_code==404
    with sessions() as db:
        db.delete(db.get(DocumentRecord,10)); db.commit()
        assert db.get(TranslationRecord,linked['id']).document_id is None
    assert c.delete(f"/api/translations/history/{linked['id']}",headers=headers(2)).status_code==204

def test_auth_audit_no_secrets(setup):
    c,sessions=setup
    bad='wrongpassword!'
    assert c.post('/api/auth/login',json={'identifier':'regular01','password':bad}).status_code==401
    assert c.post('/api/auth/login',json={'identifier':'regular01','password':'testpass123'}).status_code==200
    assert c.post('/api/account/password',headers=headers(2),json={'current_password':'testpass123','new_password':'newpassword123'}).status_code==200
    with sessions() as db:
        logs=db.scalars(select(ActivityLog)).all()
        assert [(x.activity_type,x.status) for x in logs]==[('login','failed'),('login','success'),('password_change','success')]
        assert logs[0].actor_user_id is None and logs[0].target_user_id==2
        assert all(bad not in (x.description or '') and 'testpass123' not in (x.description or '') for x in logs)

def test_registration_otp_and_password_reset_audit(setup, monkeypatch):
    c,sessions=setup
    sent={}
    monkeypatch.setattr(auth,'send_otp_email',lambda email, otp, *, purpose: sent.update({purpose:otp}))
    r=c.post('/api/auth/register',json={'username':'newreader','email':'newreader@example.com','password':'testpass123','privacy_accepted':True})
    assert r.status_code==201, r.text
    challenge=r.json()['challenge_id']
    wrong='000000' if sent['registration']!='000000' else '111111'
    assert c.post('/api/auth/verify-otp',json={'challenge_id':challenge,'otp':wrong}).status_code==400
    assert c.post('/api/auth/verify-otp',json={'challenge_id':challenge,'otp':sent['registration']}).status_code==200
    assert c.post('/api/auth/forgot-password',json={'email':'regular01@example.com'}).status_code==202
    r=c.post('/api/auth/reset-password',json={'email':'regular01@example.com','otp':sent['password_reset'],'new_password':'newpassword123','confirm_new_password':'newpassword123'})
    assert r.status_code==200,r.text
    with sessions() as db:
        logs=db.scalars(select(ActivityLog).order_by(ActivityLog.id)).all()
        assert [(x.activity_type,x.status) for x in logs]==[('registration','success'),('email_verification','failed'),('email_verification','success'),('login','success'),('password_reset','success')]
        assert all(x.description is None or 'Request rejected' in x.description for x in logs)
