<p align="center">
  <img src="raaste_logo.png" alt="Raaste Logo" width="160">
</p>

<h1 align="center">Raaste</h1>

<p align="center">
  <strong>Explore India like a local.</strong><br>
  A personal, AI-powered travel guide for Indian domestic travel — before you go, while you're there, and after you leave.
</p>

<p align="center">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-02569B?logo=flutter&logoColor=white">
  <img alt="FastAPI" src="https://img.shields.io/badge/FastAPI-009688?logo=fastapi&logoColor=white">
  <img alt="PostgreSQL" src="https://img.shields.io/badge/PostgreSQL-4169E1?logo=postgresql&logoColor=white">
  <img alt="Supabase" src="https://img.shields.io/badge/Supabase-3ECF8E?logo=supabase&logoColor=white">
  <img alt="OpenAI" src="https://img.shields.io/badge/OpenAI-412991?logo=openai&logoColor=white">
</p>

---

## 📱 App Preview

| Opening Screen | Welcome Screen | Login |
|:--:|:--:|:--:|
| <img src="raaste_openingscreen.png" width="240"> | <img src="raaste_welcomescreen.png" width="240"> | <img src="raaste_login.png" width="240"> |

| Sign Up | Home | Explore |
|:--:|:--:|:--:|
| <img src="raaste_signup.png" width="240"> | <img src="raaste_homepage.png" width="240"> | <img src="raaste_explore.png" width="240"> |

| Profile |
|:--:|
| <img src="raaste_profile.png" width="240"> |

---

## ✨ What is Raaste?

Raaste is an AI travel guide for Indian domestic travel — like having a well-travelled local friend who's already been everywhere and tells you what's actually worth it, how transport really works, what things should cost, and where the locals eat. **Not a booking app. Not a delivery app. A guide.**

It's built around the Indian traveller specifically: Uber doesn't work everywhere, local cab rates are negotiable, Jain/Halal/Veg requirements are serious, monsoon changes what's accessible, and a ₹500 trip and a ₹5,000 trip need completely different advice.

The app is organized around three travel phases:

1. **Researcher (Before Trip)** — A specific, opinionated pre-trip briefing: how transport works, real costs, what's worth it vs. tourist traps, a day-by-day plan tuned to your interests, what to pack, and local customs.
2. **Companion (During Trip)** — Ask the guide anything about where you are right now. It knows your saved trip, your preferences, and your itinerary — so it won't send a Jain traveller to a non-veg place or suggest a 2-hour drive for a 30-minute window.
3. **Debrief (After Trip)** — A quick review that feeds the knowledge base and improves the guide for the next traveller.

> ⚠️ All prices and timings are a research starting point, not a real-time database — the app always tells you to confirm directly.

---

## 🚀 Features

> Legend: ✅ working · 🟡 partial / wired but thin · 🔲 placeholder / planned

### Mobile App (Flutter)

- ✅ **Authentication** — Email/password and Google sign-in via Supabase Auth.
- ✅ **Onboarding & Profile Setup** — One-time travel style, dietary preference, companions, budget, and interests. These feed directly into AI prompts.
- ✅ **Home** — Search city guides, see a current or recent trip and check the sources for published destinations.
- ✅ **Destination Detail + Destination Chat** — Research-backed destination pages and a conversational chat that builds a custom trip plan from your intake. This is the app's strongest feature.
- ✅ **AI Itinerary Generation** — Day-by-day plans generated from published guides or bundled research, routing data (Google Route Matrix), and the user's interests + dietary rules.
- ✅ **Itinerary Curation** — Post-generation curation logic that removes duplicates, generic fillers, and off-brief stops by matching the AI plan back against the research catalog.
- ✅ **Food & Restaurants** — Restaurant recommendations filtered by strict dietary tags (Veg / Non-veg / Jain / Halal / Vegan / Eggetarian).
- ✅ **Stay Search** — Search for hotels/homestays via Nominatim (OpenStreetMap) with Google Geocoding fallback.
- ✅ **Checklists** — AI-generated trip checklists synced via Supabase.
- ✅ **My Trips** — Save and manage trips (Supabase-backed), open them in the in-trip companion, and revise them later.
- ✅ **In-Trip Companion** — Full conversational companion for a saved trip. Supports local itinerary edits ("replace this stop with a museum nearby"), alternative suggestions, and AI fallback regeneration.
- 🟡 **Explore** — UI exists, but the `explore` route currently renders the Food screen and most tiles show "Implementing Soon."
- 🟡 **Profile** — View/edit basics and personal information; several settings rows are "Implementing Soon."

> Lonavala, Varanasi and Hyderabad ship as fallback guides. [Research Studio](docs/RESEARCH.md) adds reviewed destinations without another app release. The initial mobile update and backend setup are required.

### Backend API (FastAPI)

The app uses FastAPI for AI planning, destination research, moderation and published guides. Supabase Auth signs people in. Saved trips and checklists sync with Supabase. A separate worker drafts and rechecks guides for editors.

---

## 🛠 Tech Stack

| Layer | Technology |
|-------|------------|
| Mobile app | Flutter, Dart |
| State management | BLoC / `flutter_bloc` |
| Navigation | `go_router` |
| Dependency injection | `get_it` |
| Networking | `dio`, Supabase client |
| Local storage | `shared_preferences` |
| Backend API | Python + FastAPI |
| Database | PostgreSQL |
| Auth & realtime | Supabase Auth / Supabase realtime |
| Cache & tasks | Redis + Celery |
| AI / LLM | OpenAI GPT |
| Maps & routing | Google Maps Platform + OpenStreetMap (Nominatim) |

---

## 📁 Monorepo Structure

```
Raaste/
├── apps/
│   └── mobile/                    # Flutter app
│       ├── lib/features/          # Feature-first modules
│       │   ├── auth/
│       │   ├── home/
│       │   ├── explore/
│       │   ├── destination/       # Destination detail + chat + itinerary curation
│       │   ├── food/              # Restaurant recommendations
│       │   ├── trip/              # Trip planning, itinerary, saved trips
│       │   ├── checklist/         # AI-generated trip checklists
│       │   ├── companion/         # In-trip AI companion + local itinerary edits
│       │   ├── research/          # Catalogue, evidence review and trip feedback
│       │   ├── profile/
│       │   └── onboarding/
│       └── assets/research/       # Destination research JSON assets
├── services/
│   └── api/                       # FastAPI backend
│       ├── app/api/v1/endpoints/  # API routes
│       ├── app/research/          # Search, verification, storage and worker
│       ├── app/services/          # Business logic
│       ├── app/models/            # SQLAlchemy models
│       ├── app/schemas/           # Pydantic schemas
│       └── app/jobs/              # Background jobs (Celery)
├── supabase/
│   └── migrations/                # Supabase SQL migrations
├── docs/                          # Product & architecture docs
├── docker-compose.yml             # Local infrastructure
└── README.md
```

---

## 🏗 Architecture

- **Mobile:** Feature-first, Clean Architecture-inspired folders (`data`, `domain`, `presentation`). BLoC handles auth state; screens use `StatefulWidget` + repositories. `go_router` manages navigation.
- **Research Studio** — Editors sign in with Supabase. A worker searches six topics, checks the cited pages and records claims for review. Approved versions are published atomically. The Flutter app refreshes the catalogue and caches guides for offline use until expiry.
- **AI requests** — The app sends authenticated planning requests to FastAPI. Keep AI credentials and Supabase service keys on the server. Rotate any secrets included in older builds.

Full details are in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

---

## 🚀 Getting Started

### Prerequisites

- Flutter 3.29.3 (Dart 3.7) or compatible
- Python 3.11+
- Docker & Docker Compose (for Postgres/Redis)
- A Supabase project
- Ollama with a local model, or a server-side OpenAI key if explicitly configured
- A Google Maps API key (for routing/geocoding)

### Mobile

```bash
cd apps/mobile
cp .env.example .env
# Edit the public Supabase, API URL and restricted Maps settings.
flutter pub get
dart tool/public_config.dart
flutter run
```

Only public.env is bundled. Generate it again whenever the mobile configuration changes. Follow [the research setup](docs/RESEARCH.md) for local networking and production settings.

### Backend

```bash
cd services/api
python -m venv .venv
source .venv/bin/activate  # On Windows: .venv\Scripts\activate
pip install -r requirements.txt
cp .env.example .env       # Set Supabase and local model settings
uvicorn app.main:app --reload
# In a second terminal with the same environment
python -m app.research.worker
```

### Supabase Migrations

Apply the SQL migrations in `supabase/migrations/` to your Supabase project to create tables for saved trips, checklists, restaurants and research. Set the confirmed editor addresses on the backend as described in [Research Studio](docs/RESEARCH.md).

### Infrastructure (local)

```bash
docker-compose up -d
```

With services/api/.env configured, this starts PostgreSQL, Redis, the API and the research worker.

---

## 📡 Backend API

FastAPI auto-generates interactive docs at:

- Swagger UI: http://localhost:8000/docs
- ReDoc: http://localhost:8000/redoc

Key endpoints:

| Method | Endpoint | Description |
|--------|----------|-------------|
| GET | `/api/v1/research/catalog` | Current published guides |
| POST | `/api/v1/research/runs` | Queue destination research (editor) |
| POST | `/api/v1/research/responses` | Authenticated planning and checklists |
| POST | `/api/v1/auth/otp/send` | Request an OTP |
| POST | `/api/v1/auth/otp/verify` | Verify OTP and receive a JWT |
| GET | `/api/v1/destinations` | Browse/search destinations |
| GET | `/api/v1/destinations/{slug}` | Destination details |
| POST | `/api/v1/trips` | Create a trip |
| GET | `/api/v1/trips/{trip_id}` | Get trip itinerary |
| GET/POST | `/api/v1/checklists/*` | Generate and manage checklists |
| POST | `/api/v1/companion/ask` | Ask the AI travel companion |
| POST | `/api/v1/reviews` | Submit a post-trip review |
| GET/PUT | `/api/v1/profile/me` | User profile |

See [`docs/API_CONTRACTS.md`](docs/API_CONTRACTS.md) for the full contract.

---

## Usage and costs

An editor starts a full guide and can revisit individual topics. Local Ollama inference has no per-token provider charge. It needs a running computer and online sources. Optional OpenAI and Google Places requests can incur charges. The service limits research requests per day and planning requests per user. See [Research Studio](docs/RESEARCH.md) for the controls and recorded usage.

---

## 🧪 Running Tests

### Backend

```bash
cd services/api
source .venv/bin/activate  # On Windows: .venv\Scripts\activate
pytest
```

### Mobile

```bash
cd apps/mobile
flutter test
flutter analyze lib test tool
```

---

## 📄 Documentation

- [Research Studio](docs/RESEARCH.md) — Setup, approval, testing and publishing
- [`docs/PRODUCT_CONTEXT.md`](docs/PRODUCT_CONTEXT.md) — Product vision, target audience, the three phases, and monetisation model
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — System architecture and tech decisions
- [`docs/API_CONTRACTS.md`](docs/API_CONTRACTS.md) — Backend API contracts
- [`docs/STATUS.md`](docs/STATUS.md) — Honest internal status, gaps, and launch blockers

---

## Release checklist

- Configure the hosting environment and run the Supabase migrations and access tests in a test project.
- Verify real citation quality and access with an editor account and a traveller account.
- Build and test both platforms. Keep the API URL on HTTPS for distribution.
- Some legacy settings and the Explore screen remain unfinished.

---

## 🤝 Contributing

Raaste is an active work in progress. If you want to contribute, start by reading the docs in the `docs/` folder and then pick up an open issue or improvement area.

---

## 📝 License

This project is proprietary and maintained by the Raaste team.

---

<p align="center">
  Made with ❤️ for travelers in India.
</p>
