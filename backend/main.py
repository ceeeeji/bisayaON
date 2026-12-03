from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from translation import router as translation_router
from tts import router as tts_router

from admin import router as admin_router
from preferences import router as preferences_router
from auth import router as auth_router
from account import router as account_router
from documents import router as documents_router


app = FastAPI(title="bisayaON API")


# Development origins: Flutter Web on this computer, including changing ports.
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"^http://(?:localhost|127\.0\.0\.1)(?::[0-9]+)?$",
    allow_credentials=False,
    allow_methods=["GET", "POST", "PATCH", "DELETE"],
    allow_headers=["Authorization", "Content-Type"],
)


app.include_router(admin_router)
app.include_router(preferences_router)
app.include_router(auth_router)
app.include_router(account_router)
app.include_router(documents_router)
app.include_router(translation_router)
app.include_router(tts_router)

@app.exception_handler(RequestValidationError)
async def validation_error_handler(
    request: Request,
    exc: RequestValidationError,
):
    errors = [
        {
            "loc": error["loc"],
            "msg": error["msg"],
            "type": error["type"],
        }
        for error in exc.errors()
    ]

    return JSONResponse(
        status_code=422,
        content={"detail": errors},
    )


@app.get("/health")
def activity_health_check():
    return {"status": "ok"}