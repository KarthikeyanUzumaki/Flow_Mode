# Flow Mode — Supabase Cloud Task-Sync Bridge

One-way cloud inbox bridge allowing external prompts or scripts to push tasks into Supabase `public.incoming_tasks`, which Flow Mode pulls automatically into its local Drift SQLite database on startup, app resume, or manually from **Settings → Cloud Inbox → Sync Cloud Inbox**.

## 1. Create Supabase Table & RLS Policies

Run [`schema.sql`](schema.sql) in your Supabase project's **SQL Editor**.

## 2. Run the Flutter App with Supabase Keys

Flow Mode stays 100% offline-safe when `--dart-define` keys are omitted. To enable cloud sync:

```bash
flutter run \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT_ID.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
```

Or for a release APK:

```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT_ID.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
```

## 3. Run the Python Webhook Server

```bash
cd tools/supabase_bridge
pip install -r requirements.txt

export GEMINI_API_KEY="your-gemini-api-key"
export SUPABASE_URL="https://YOUR_PROJECT_ID.supabase.co"
export SUPABASE_SERVICE_ROLE_KEY="your-service-role-or-anon-key"

uvicorn bridge_server:app --host 0.0.0.0 --port 8000
```

## 4. Test with `curl`

```bash
curl -X POST http://127.0.0.1:8000/log-task \
  -H "Content-Type: application/json" \
  -d '{
    "prompt": "High priority: Prepare quarterly architecture deck tomorrow at 2:30 PM for 45 minutes under work",
    "timezone": "Asia/Kolkata"
  }'
```
