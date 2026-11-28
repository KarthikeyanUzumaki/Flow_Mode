"""FastAPI webhook bridge that parses natural-language prompts via Gemini 2.5 Flash
into structured Flow Mode tasks and inserts them into Supabase `incoming_tasks`.
"""

from __future__ import annotations

import os
from datetime import datetime
from typing import Literal, Optional
from zoneinfo import ZoneInfo

from fastapi import FastAPI, HTTPException
from google import genai
from google.genai import types
from pydantic import BaseModel, Field
from supabase import Client, create_client

VALID_CATEGORIES = Literal[
    "cat_study",
    "cat_work",
    "cat_personal",
    "cat_fitness",
    "cat_health",
    "cat_other",
]


class LogTaskRequest(BaseModel):
    prompt: str = Field(..., min_length=1, description="Natural-language task prompt")
    timezone: str = Field(
        default="Asia/Kolkata",
        description="IANA timezone for resolving relative dates like today/tomorrow",
    )


class ParsedTask(BaseModel):
    title: str = Field(..., description="Concise actionable task title")
    description: Optional[str] = Field(
        default=None, description="Optional short details or notes"
    )
    priority: Literal["high", "medium", "low"] = Field(
        default="medium", description="Task urgency"
    )
    category_id: Optional[VALID_CATEGORIES] = Field(
        default="cat_other",
        description="Matching Flow Mode category ID",
    )
    due_date: Optional[str] = Field(
        default=None,
        description="Local calendar date in YYYY-MM-DD format, or null if unscheduled",
    )
    scheduled_time: Optional[int] = Field(
        default=None,
        ge=0,
        le=1439,
        description="Minutes from midnight (0..1439), e.g. 9:30 AM = 570, 5:00 PM = 1020",
    )
    estimated_minutes: Optional[int] = Field(
        default=None,
        gt=0,
        description="Estimated duration in minutes (> 0), or null",
    )


app = FastAPI(title="Flow Mode Supabase Task Bridge", version="1.0.0")


def _get_gemini_client() -> genai.Client:
    api_key = os.environ.get("GEMINI_API_KEY")
    if not api_key:
        raise RuntimeError("Missing GEMINI_API_KEY environment variable.")
    return genai.Client(api_key=api_key)


def _get_supabase_client() -> Client:
    url = os.environ.get("SUPABASE_URL")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY") or os.environ.get(
        "SUPABASE_ANON_KEY"
    )
    if not url or not key:
        raise RuntimeError(
            "Missing SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY (or SUPABASE_ANON_KEY)."
        )
    return create_client(url, key)


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}


@app.post("/log-task", status_code=201)
def log_task(body: LogTaskRequest) -> dict[str, object]:
    try:
        tz = ZoneInfo(body.timezone)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=f"Invalid timezone: {exc}") from exc

    now_local = datetime.now(tz)
    system_instruction = (
        "Convert the user's natural-language request into a structured Flow Mode task. "
        f"Current local datetime is {now_local.strftime('%Y-%m-%d %H:%M (%A)')} in {body.timezone}. "
        "Resolve relative dates such as 'today', 'tomorrow', or weekday names into YYYY-MM-DD. "
        "Convert times of day into integer minutes from midnight (0..1439). "
        "Pick the closest category_id from: cat_study, cat_work, cat_personal, cat_fitness, cat_health, cat_other."
    )

    try:
        gemini = _get_gemini_client()
        response = gemini.models.generate_content(
            model="gemini-2.5-flash",
            contents=body.prompt.strip(),
            config=types.GenerateContentConfig(
                system_instruction=system_instruction,
                response_mime_type="application/json",
                response_schema=ParsedTask,
                temperature=0.1,
            ),
        )
        parsed = ParsedTask.model_validate_json(response.text)
    except Exception as exc:
        raise HTTPException(
            status_code=502, detail=f"Failed to parse prompt with Gemini: {exc}"
        ) from exc

    payload = {
        "title": parsed.title.strip(),
        "description": parsed.description.strip() if parsed.description else None,
        "priority": parsed.priority,
        "category_id": parsed.category_id,
        "due_date": parsed.due_date,
        "scheduled_time": parsed.scheduled_time,
        "estimated_minutes": parsed.estimated_minutes,
        "synced": False,
    }

    try:
        sb = _get_supabase_client()
        result = sb.table("incoming_tasks").insert(payload).execute()
    except Exception as exc:
        raise HTTPException(
            status_code=502, detail=f"Failed to insert task into Supabase: {exc}"
        ) from exc

    inserted = result.data[0] if result.data else payload
    return {"status": "queued", "task": inserted}
