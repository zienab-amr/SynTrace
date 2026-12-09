<p align="center">
  <img src="./assets/header.svg" width="100%" alt="SynTrace — AI-Powered Software Engineering Intelligence Platform"/>
</p>

<p align="center">
  <img src="https://readme-typing-svg.demolab.com?font=Fira+Code&weight=600&size=22&duration=3200&pause=900&color=16B8A6&center=true&vCenter=true&width=820&height=50&lines=Turn+Project+Activity+Into+Project+Intelligence;Jira+%C2%B7+GitHub+%C2%B7+Meetings+%C2%B7+Docs+%E2%86%92+One+Knowledge+Graph;Ask+Jarvis.+Get+answers+grounded+in+your+project.;Permission-aware+%C2%B7+Multi-tenant+%C2%B7+Event-driven" alt="Typing animation"/>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/.NET-10-512BD4?style=for-the-badge&logo=dotnet&logoColor=white" alt=".NET 10"/>
  <img src="https://img.shields.io/badge/React-Web-20232A?style=for-the-badge&logo=react&logoColor=61DAFB" alt="React"/>
  <img src="https://img.shields.io/badge/Flutter-Mobile-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter"/>
  <img src="https://img.shields.io/badge/Python-AI-3776AB?style=for-the-badge&logo=python&logoColor=white" alt="Python"/>
  <img src="https://img.shields.io/badge/Neo4j-Knowledge%20Graph-4581C3?style=for-the-badge&logo=neo4j&logoColor=white" alt="Neo4j"/>
  <img src="https://img.shields.io/badge/Status-Actively%20Evolving-16B8A6?style=for-the-badge" alt="Status"/>
</p>

<p align="center"><img src="./assets/divider.svg" width="100%" alt=""/></p>

# 🧠 What is SynTrace?

**SynTrace is an AI-powered Software Engineering Intelligence Platform that turns disconnected development activity into structured, connected, and actionable knowledge.**

Software teams already live across many tools:

| Tool | Holds |
| ---- | ----- |
| 🟦 **Jira** | Tasks, bugs, project management |
| ⬛ **GitHub** | Source code, commits, pull requests |
| 🟧 **Meetings** | Decisions and requirements |
| 🟪 **Docs** | Technical knowledge and specifications |

The problem? **They don't talk to each other.** Decisions get buried in conversations, requirements drift away from implementation, and developers burn hours hunting for context.

**SynTrace closes that gap.** It connects project activity, understands how the pieces relate, and gives an AI assistant, **Jarvis**, a unified knowledge environment to answer questions, retrieve context, and support better engineering decisions.

> 💡 **The vision:** not another project management tool, but an **intelligence layer** that understands your entire software project.

---

# 💬 See Jarvis in Action

> *Illustrative example of the intended experience.*

```text
👩‍💻 You     ▸  Why did we change the login flow last sprint?

🤖 Jarvis  ▸  The change originated in a planning meeting, where the team decided to
              shorten session lifetimes (captured as a requirement).
              It was implemented in a related pull request and tracked by a Jira task.
              Sources: Meeting notes · Jira task · GitHub PR
              (shown only if you have permission to access them)
```

Instead of searching three tools and asking two teammates, you ask once and get an answer **grounded in your project's real context**.

---

# 🔄 How SynTrace Works

<p align="center">
  <img src="./assets/pipeline.svg" width="100%" alt="Connect → Collect → Process → Connect Knowledge → Understand & Assist"/>
</p>

1. **Connect** — Link sources such as Jira and GitHub.
2. **Collect** — Receive activity through APIs, webhooks, and background processes.
3. **Process** — Validate and organize incoming data via backend services and async workers.
4. **Connect Knowledge** — Store entities and their relationships in SQL Server and the Neo4j knowledge graph.
5. **Understand & Assist** — Jarvis retrieves relevant context and answers according to the user's permissions.

<p align="center"><img src="./assets/divider.svg" width="100%" alt=""/></p>

# ✨ Core Capabilities

<details open>
<summary><b>🔗 1. Unified Project Integrations</b></summary>

<br/>

- **Jira:** Projects, issues, tasks, bugs, and metadata.
- **GitHub:** Repositories, commits, development activity, and engineering context.
- **Documentation:** Technical documents, requirements, and project knowledge.
- **Meeting Knowledge:** Discussions, decisions, and requirements from team meetings.

Everything scattered, brought into one connected environment.

</details>

<details>
<summary><b>🤖 2. Jarvis — AI Engineering Assistant</b></summary>

<br/>

Talk to your project in natural language.

- Context-aware project Q&A.
- Knowledge retrieval across connected sources.
- Project and technical information discovery.
- Conversation history and management.
- **Permission-aware** access to knowledge.
- Asynchronous AI processing for long-running requests.

</details>

<details>
<summary><b>🕸️ 3. Knowledge Graph</b></summary>

<br/>

SynTrace uses **Neo4j** so retrieval can follow *relationships*, not just match isolated documents.

```mermaid
graph LR
    ORG((Organization)) --> EMP[Employees]
    ORG --> PRJ[Projects]
    PRJ --> TSK[Tasks & Bugs]
    PRJ --> REQ[Requirements]
    REQ --> DOC[Documentation]
    TSK --> COM[Commits & PRs]
    MTG[Meetings] --> DEC[Decisions]
    DEC --> REQ
    COM -.implements.-> REQ
```

*Simplified conceptual model of the entities and relationships.*

</details>

<details>
<summary><b>🏢 4. Multi-Tenant Architecture</b></summary>

<br/>

- Organization-level data isolation.
- Employee-specific identity resolution.
- Tenant-aware data access.
- Permission-scoped knowledge retrieval.
- Role-based authorization with centralized permission management.

Security is enforced across application layers, so users only see what they're authorized to see.

</details>

<details>
<summary><b>⚡ 5. Real-Time & Asynchronous Processing</b></summary>

<br/>

- **RabbitMQ** for message-based communication.
- **SignalR** for real-time updates.
- Background workers for heavy processing.
- Webhooks for external events, verified with **HMAC**.

Slow work never blocks the user-facing request.

</details>

<details>
<summary><b>🗣️ 6. Meeting Intelligence <i>(in progress)</i></b></summary>

<br/>

- Meeting rooms and participant management.
- Real-time audio powered by **LiveKit**.
- Capturing discussions.
- Extracting requirements and decisions.
- Linking meeting knowledge to existing project context.
- Flagging ambiguous or conflicting requirements for **human review**.

</details>

<p align="center"><img src="./assets/divider.svg" width="100%" alt=""/></p>

# 🏗️ System Architecture

SynTrace follows **Clean Architecture** with **CQRS + MediatR**. Components communicate through well-defined interfaces and asynchronous messaging.

```mermaid
flowchart TB

    U[Developers & Project Managers]

    subgraph Clients
        W[React Web Application]
        M[Flutter Application]
    end

    subgraph Backend["ASP.NET Core Backend"]
        API[REST API]
        AUTH[Authentication & Authorization]
        CQRS[CQRS + MediatR]
        TENANT[Multi-Tenant Layer]
        HUB[SignalR Hubs]
    end

    subgraph Integrations
        J[Jira]
        G[GitHub]
        WH[Verified Webhooks]
    end

    subgraph Infrastructure
        SQL[(SQL Server)]
        REDIS[(Redis)]
        MQ[RabbitMQ]
        NEO[(Neo4j)]
    end

    subgraph AI["AI Services"]
        AIS[Python AI Service]
        CON[AI Consumer]
        KW[Knowledge Worker]
        LLM[Embedding / AI Models]
    end

    U --> W
    U --> M

    W --> API
    M --> API

    API --> AUTH
    API --> CQRS
    API --> TENANT
    API --> HUB

    J --> WH
    G --> WH
    WH --> API

    CQRS --> SQL
    CQRS --> REDIS
    CQRS --> NEO
    CQRS --> MQ

    MQ --> CON
    CON --> AIS
    AIS --> KW
    KW --> NEO
    KW --> LLM

    HUB --> W
    HUB --> M
```

### Architectural Principles

| Principle | What it means here |
| --------- | ------------------ |
| **Separation of Concerns** | Independent application responsibilities |
| **Clean Architecture** | Domain logic isolated from infrastructure |
| **CQRS** | Commands and queries are separate |
| **Event-Driven** | Async communication through RabbitMQ |
| **Multi-Tenancy** | Organization-aware data isolation |
| **Secure Integrations** | Verified external events, controlled API access |
| **Scalable AI** | Dedicated workers for knowledge ingestion |

---

# 🛠️ Technology Stack

<p align="center">
  <img src="https://img.shields.io/badge/ASP.NET%20Core-512BD4?style=for-the-badge&logo=dotnet&logoColor=white" alt="ASP.NET Core"/>
  <img src="https://img.shields.io/badge/C%23-239120?style=for-the-badge&logo=csharp&logoColor=white" alt="C#"/>
  <img src="https://img.shields.io/badge/SignalR-Realtime-512BD4?style=for-the-badge" alt="SignalR"/>
  <img src="https://img.shields.io/badge/MediatR-CQRS-0B7285?style=for-the-badge" alt="MediatR"/>
</p>
<p align="center">
  <img src="https://img.shields.io/badge/React-20232A?style=for-the-badge&logo=react&logoColor=61DAFB" alt="React"/>
  <img src="https://img.shields.io/badge/TypeScript-3178C6?style=for-the-badge&logo=typescript&logoColor=white" alt="TypeScript"/>
  <img src="https://img.shields.io/badge/Flutter-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter"/>
  <img src="https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white" alt="Dart"/>
</p>
<p align="center">
  <img src="https://img.shields.io/badge/Python-3776AB?style=for-the-badge&logo=python&logoColor=white" alt="Python"/>
  <img src="https://img.shields.io/badge/Neo4j-4581C3?style=for-the-badge&logo=neo4j&logoColor=white" alt="Neo4j"/>
  <img src="https://img.shields.io/badge/SQL%20Server-CC2927?style=for-the-badge&logo=microsoftsqlserver&logoColor=white" alt="SQL Server"/>
  <img src="https://img.shields.io/badge/Redis-DC382D?style=for-the-badge&logo=redis&logoColor=white" alt="Redis"/>
  <img src="https://img.shields.io/badge/RabbitMQ-FF6600?style=for-the-badge&logo=rabbitmq&logoColor=white" alt="RabbitMQ"/>
</p>
<p align="center">
  <img src="https://img.shields.io/badge/Docker-2496ED?style=for-the-badge&logo=docker&logoColor=white" alt="Docker"/>
  <img src="https://img.shields.io/badge/AWS-232F3E?style=for-the-badge" alt="AWS"/>
  <img src="https://img.shields.io/badge/Nginx-009639?style=for-the-badge&logo=nginx&logoColor=white" alt="Nginx"/>
  <img src="https://img.shields.io/badge/GitHub%20Actions-2088FF?style=for-the-badge&logo=githubactions&logoColor=white" alt="GitHub Actions"/>
  <img src="https://img.shields.io/badge/LiveKit-Meetings-1F2937?style=for-the-badge" alt="LiveKit"/>
</p>

---

# 🔐 Security & Reliability

| Area | Implementation |
| ---- | -------------- |
| 🔑 Authentication | JWT-based authentication |
| 🛡️ Authorization | Role-based and permission-based access |
| 🏢 Tenant Isolation | Company-scoped data access |
| 🪝 External Webhooks | HMAC verification |
| 🌐 API Communication | Secure REST APIs |
| 🧠 Knowledge Access | Permission-scoped retrieval |
| 📨 Background Processing | RabbitMQ |
| ⚡ Real-Time Updates | SignalR |

Plus secure configuration management, protected secrets, and controlled access to external integrations.

---

# 📁 Repository Structure

```text
SynTrace/
│
├── .github/
│   └── workflows/          # CI/CD workflows
│
├── assets/                 # README animations (SVG)
│
├── backend/                # ASP.NET Core backend
│   ├── Domain/
│   ├── Application/
│   ├── Infrastructure/
│   └── API/
│
├── ai-service/             # Python AI services
│   ├── consumer/
│   └── knowledge-worker/
│
├── frontend/
│   └── web/                # React web application
│
├── mobile/                 # Flutter application
│
├── nginx/                  # Reverse proxy configuration
│
├── security/               # Security-related resources
│
├── docker-compose.yml      # Container orchestration
├── .env.example            # Environment configuration template
└── .gitignore
```

> Folder descriptions represent logical components. Internal organization may evolve as development continues.

---

# 🐳 Running SynTrace

SynTrace uses Docker Compose to orchestrate its services and infrastructure.

**Prerequisites:** Git · Docker Desktop or Docker Engine · Docker Compose · external integration credentials and AI configuration.

### 1. Clone

```bash
git clone https://github.com/zienab-amr/SynTrace.git
cd SynTrace
```

### 2. Configure

```bash
cp .env.example .env
```

Fill in credentials, database settings, and service endpoints.

> ⚠️ **Never commit real credentials, API keys, or production secrets.**

### 3. Launch

```bash
docker compose up -d --build
docker compose ps
```

### 4. Open the services

| Service | Local Port |
| ------- | ---------: |
| Backend API | `8081` |
| RabbitMQ Management | `15672` |
| Neo4j Browser | `7474` |
| Neo4j Bolt | `7687` |

Frontend and mobile access depend on their configured development or deployment environments.

---

# 🎯 Project Goals

- 🧩 Reduce knowledge fragmentation.
- 🔗 Connect requirements with implementation.
- 🤝 Improve collaboration between developers and stakeholders.
- 🔍 Make engineering knowledge searchable and understandable.
- 🤖 Enable context-aware AI assistance.
- 🔒 Maintain secure, organization-specific knowledge boundaries.

---

# 👥 The Team

| Area | Responsibility |
| ---- | -------------- |
| ⚙️ Backend & DevOps | Backend architecture, APIs, integrations, infrastructure, deployment |
| 🧠 AI Engineering | AI services, knowledge processing, intelligent retrieval |
| 🌐 Web Development | React web application and user experience |
| 📱 Mobile Development | Flutter application and mobile experience |

---

# 🚧 Development Status

SynTrace is actively evolving, with ongoing work on:

- [x] Backend services and integrations
- [x] Multi-tenant authorization
- [ ] AI knowledge processing enhancements
- [ ] Web and mobile applications
- [ ] Real-time communication
- [ ] Meeting intelligence

> Some capabilities are still under development, and details may change. *(Adjust the checkboxes to match your real progress.)*

---

# 📌 Project Information

| Item | Details |
| ---- | ------- |
| Project | SynTrace |
| Category | AI-Powered Software Engineering Platform |
| Backend | ASP.NET Core / .NET 10 |
| Web | React |
| Mobile | Flutter |
| AI | Python |
| Architecture | Clean Architecture + CQRS |
| Messaging | RabbitMQ |
| Graph Database | Neo4j |
| Relational Database | SQL Server |
| Cache | Redis |
| Deployment | Docker + AWS |

---

<div align="center">

### 💡 Engineering is more than writing code.
### It's understanding how everything connects.

**SynTrace — Bringing Your Software Project's Knowledge Together.**

<br/>

<a href="https://github.com/zienab-amr/SynTrace">
  <img src="https://img.shields.io/badge/⭐%20Star%20SynTrace-181717?style=for-the-badge&logo=github&logoColor=white" alt="Star SynTrace"/>
</a>

<br/><br/>

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:071B33,50:087E8B,100:16B8A6&height=120&section=footer&animation=twinkling" width="100%" alt="Footer"/>

</div>
