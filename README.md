<div align="center">

<img src="./assets/header.svg" width="100%" alt="SynTrace — AI-Powered Software Engineering Intelligence Platform"/>

<br/>

<img src="https://readme-typing-svg.demolab.com?font=Fira+Code&weight=600&size=22&duration=3200&pause=900&color=16B8A6&center=true&vCenter=true&width=840&height=50&lines=Turn+Project+Activity+Into+Project+Intelligence;Jira+%C2%B7+GitHub+%C2%B7+Meetings+%C2%B7+Docs+%E2%86%92+One+Knowledge+Graph;Ask+Jarvis.+Get+Answers+Grounded+in+Your+Real+Project.;Multi-Tenant+%C2%B7+Permission-Aware+%C2%B7+Event-Driven" alt="SynTrace Tagline Animation"/>

<br/>

<p>
  <img src="https://img.shields.io/badge/.NET-10-512BD4?style=for-the-badge&logo=dotnet&logoColor=white" alt=".NET 10"/>
  <img src="https://img.shields.io/badge/React-Web-20232A?style=for-the-badge&logo=react&logoColor=61DAFB" alt="React"/>
  <img src="https://img.shields.io/badge/Flutter-Mobile-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter"/>
  <img src="https://img.shields.io/badge/Python-AI%20Engine-3776AB?style=for-the-badge&logo=python&logoColor=white" alt="Python"/>
  <img src="https://img.shields.io/badge/Neo4j-Knowledge%20Graph-4581C3?style=for-the-badge&logo=neo4j&logoColor=white" alt="Neo4j"/>
  <img src="https://img.shields.io/badge/Status-Actively%20Evolving-16B8A6?style=for-the-badge" alt="Status"/>
</p>

<p>
  <a href="#overview"><b>Overview</b></a> &nbsp;·&nbsp;
  <a href="#jarvis"><b>Jarvis AI</b></a> &nbsp;·&nbsp;
  <a href="#capabilities"><b>Capabilities</b></a> &nbsp;·&nbsp;
  <a href="#architecture"><b>Architecture</b></a> &nbsp;·&nbsp;
  <a href="#tech-stack"><b>Tech Stack</b></a> &nbsp;·&nbsp;
  <a href="#security"><b>Security</b></a> &nbsp;·&nbsp;
  <a href="#quick-start"><b>Quick Start</b></a>
</p>

<br/>

<img src="./assets/divider.svg" width="100%" alt=""/>

</div>

<a id="overview"></a>

## 🧠 What is SynTrace?

**SynTrace** is an AI-powered **Software Engineering Intelligence Platform** that transforms disconnected development activity across Jira, GitHub, meetings, and documentation into a single, connected, and queryable knowledge layer.

> 💡 **The Vision:** Not another project management tool — an **intelligence layer** that connects the *why* behind engineering decisions with the *what* and *how* of implementation.

### ⚡ The Shift: Traditional Workflow vs. SynTrace

<table>
  <thead>
    <tr>
      <th width="50%" align="left">❌ Without SynTrace</th>
      <th width="50%" align="left">✅ With SynTrace</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td>Manually digging through Jira, GitHub, docs, and chat threads</td>
      <td><b>Unified project knowledge</b> indexed in one connected layer</td>
    </tr>
    <tr>
      <td>Requirements drift away from actual code implementation</td>
      <td><b>Traceable links</b> between requirements, tasks, commits, and PRs</td>
    </tr>
    <tr>
      <td>Key meeting decisions get buried and forgotten</td>
      <td><b>Structured meeting intelligence</b> linked to live project context</td>
    </tr>
    <tr>
      <td>Developers constantly interrupt teammates for context</td>
      <td><b>Jarvis AI</b> answers instantly with permission-scoped sources</td>
    </tr>
    <tr>
      <td>Flat keyword search misses how artifacts relate</td>
      <td><b>Neo4j Knowledge Graph</b> traverses real engineering relationships</td>
    </tr>
  </tbody>
</table>

---

<a id="jarvis"></a>

## 🤖 Meet Jarvis — Your Project's AI Engineering Assistant

> *Illustrative example of the intended Jarvis experience.*

```text
╭───────────────────────────────────────────────────────────────────────────────────╮
│  👩‍💻 Developer                                                                     │
│  "Why did we change the login flow last sprint, and where was it implemented?"    │
├───────────────────────────────────────────────────────────────────────────────────┤
│  🤖 Jarvis                                                                        │
│                                                                                   │
│  The login flow change originated in a sprint planning meeting, where the team    │
│  decided to shorten session lifetimes for security hardening.                     │
│                                                                                   │
│  🕸️ Knowledge Trace:                                                              │
│     Meeting Decision ──▶ Requirement ──▶ Jira Task ──▶ GitHub Pull Request        │
│                                                                                   │
│  📎 Grounded Sources (filtered by your tenant & role permissions):                │
│     • Meeting Notes  · Sprint Planning Decision                                   │
│     • Jira           · Auth Session Lifetime Task                                 │
│     • GitHub         · Related Pull Request & Commits                             │
╰───────────────────────────────────────────────────────────────────────────────────╯
```

Instead of searching three tools and pinging two teammates, you ask once and get an answer **grounded in your project's real, permission-verified context**.

---

## 🔄 How SynTrace Works

<p align="center">
  <img src="./assets/pipeline.svg" width="100%" alt="Connect → Collect → Process → Connect Knowledge → Understand & Assist"/>
</p>

| Step | Stage | What Happens Under the Hood |
| :---: | :--- | :--- |
| **01** | **Connect** | Link external project sources including Jira and GitHub |
| **02** | **Collect** | Ingest project events via APIs, HMAC-verified webhooks, and background jobs |
| **03** | **Process** | Validate, normalize, and queue data through backend services and RabbitMQ workers |
| **04** | **Build Graph** | Persist structured records in SQL Server and map entity relationships in Neo4j |
| **05** | **Assist** | Jarvis retrieves graph-connected context strictly scoped to the user's permissions |

<p align="center"><img src="./assets/divider.svg" width="100%" alt=""/></p>

<a id="capabilities"></a>

## ✨ Core Capabilities

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🔗 1. Unified Project Integrations</h3>
      Brings scattered engineering artifacts into one connected ecosystem:
      <ul>
        <li><b>Jira:</b> Projects, issues, tasks, bugs, and metadata</li>
        <li><b>GitHub:</b> Repositories, commits, PRs, and dev activity</li>
        <li><b>Docs & Meetings:</b> Specs, discussions, and decisions</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>🤖 2. Jarvis AI Assistant</h3>
      Natural-language Q&A built specifically for engineering teams:
      <ul>
        <li>Context-aware project & technical discovery</li>
        <li>Conversation history and session management</li>
        <li><b>Permission-aware</b> retrieval with async AI processing</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🕸️ 3. Neo4j Knowledge Graph</h3>
      Retrieval follows <i>relationships</i>, not just isolated text chunks:
      <ul>
        <li>Links organizations, employees, projects, and tasks</li>
        <li>Connects requirements, docs, and code artifacts</li>
        <li>Enables multi-hop reasoning across project history</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>🏢 4. Multi-Tenant Architecture</h3>
      Enterprise-ready isolation enforced across every layer:
      <ul>
        <li>Company-scoped data isolation & employee identity resolution</li>
        <li>Role-based & centralized permission management</li>
        <li>Strict tenant-aware and permission-scoped AI retrieval</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>⚡ 5. Real-Time & Event-Driven</h3>
      Heavy ingestion and AI workloads never block user requests:
      <ul>
        <li><b>RabbitMQ</b> for decoupled async messaging & workers</li>
        <li><b>SignalR</b> for live real-time client updates</li>
        <li><b>HMAC-verified webhooks</b> for secure external events</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>🗣️ 6. Meeting Intelligence <sub><i>(In Progress)</i></sub></h3>
      Turning live team discussions into traceable project knowledge:
      <ul>
        <li>Real-time audio rooms powered by <b>LiveKit</b></li>
        <li>Automated extraction of requirements and decisions</li>
        <li>Flags ambiguous or conflicting requirements for <b>human review</b></li>
      </ul>
    </td>
  </tr>
</table>

<details>
<summary><b>🕸️ Explore the Conceptual Knowledge Graph Model</b></summary>
<br/>

```mermaid
graph LR
    ORG(("🏢 Organization")) --> EMP["👤 Employees"]
    ORG --> PRJ["📁 Projects"]
    PRJ --> TSK["✅ Tasks & Bugs"]
    PRJ --> REQ["📋 Requirements"]
    REQ --> DOC["📄 Documentation"]
    TSK --> COM["💻 Commits & PRs"]
    MTG["🗣️ Meetings"] --> DEC["⚖️ Decisions"]
    DEC --> REQ
    COM -. "implements" .-> REQ

    classDef core fill:#071B33,stroke:#16B8A6,stroke-width:2px,color:#FFFFFF
    classDef entity fill:#0F2942,stroke:#087E8B,stroke-width:1.5px,color:#E2E8F0
    classDef accent fill:#087E8B,stroke:#16B8A6,stroke-width:2px,color:#FFFFFF

    class ORG core
    class EMP,PRJ,TSK,DOC,COM,MTG entity
    class REQ,DEC accent
```

*Simplified conceptual model showing how SynTrace connects people, decisions, requirements, and code.*

</details>

<p align="center"><img src="./assets/divider.svg" width="100%" alt=""/></p>

<a id="architecture"></a>

## 🏗️ System Architecture

SynTrace is engineered with **Clean Architecture** and **CQRS + MediatR**, separating domain logic from infrastructure and offloading heavy AI ingestion to dedicated asynchronous workers.

```mermaid
flowchart TB

    U["👩‍💻 Developers & Project Managers"]

    subgraph Clients["Clients"]
        W["React Web Application"]
        M["Flutter Mobile Application"]
    end

    subgraph Backend["ASP.NET Core Backend (.NET 10)"]
        API["REST API"]
        AUTH["Auth & Permissions"]
        CQRS["CQRS + MediatR"]
        TENANT["Multi-Tenant Layer"]
        HUB["SignalR Hubs"]
    end

    subgraph Integrations["External Integrations"]
        J["Jira"]
        G["GitHub"]
        WH["HMAC-Verified Webhooks"]
    end

    subgraph Infrastructure["Data & Messaging"]
        SQL[("SQL Server")]
        REDIS[("Redis Cache")]
        MQ["RabbitMQ"]
        NEO[("Neo4j Graph")]
    end

    subgraph AI["Python AI Services"]
        CON["AI Consumer"]
        AIS["Python AI Service"]
        KW["Knowledge Worker"]
        LLM["Embedding & AI Models"]
    end

    U --> W & M
    W & M --> API

    API --> AUTH & CQRS & TENANT & HUB

    J & G --> WH --> API

    CQRS --> SQL & REDIS & NEO & MQ

    MQ --> CON --> AIS --> KW
    KW --> NEO & LLM

    HUB -. "Real-time updates" .-> W & M

    classDef dark fill:#071B33,stroke:#16B8A6,stroke-width:2px,color:#FFFFFF
    classDef mid fill:#0F2942,stroke:#087E8B,stroke-width:1.5px,color:#E2E8F0
    classDef teal fill:#087E8B,stroke:#16B8A6,stroke-width:2px,color:#FFFFFF

    class U,API,AIS dark
    class W,M,AUTH,CQRS,TENANT,HUB,J,G,WH,CON,KW,LLM mid
    class SQL,REDIS,MQ,NEO teal
```

### 🧭 Architectural Principles

| Principle | Implementation in SynTrace |
| :--- | :--- |
| **Clean Architecture** | Domain logic strictly isolated from infrastructure and delivery layers |
| **CQRS + MediatR** | Commands and queries decoupled for clarity, maintainability, and scale |
| **Event-Driven** | Asynchronous background pipelines orchestrated through RabbitMQ |
| **Multi-Tenancy** | Organization-aware isolation enforced across API, data, and AI retrieval |
| **Secure Integrations** | HMAC-verified webhooks and controlled external API access |
| **Scalable AI Pipeline** | Dedicated Python consumers and knowledge workers for ingestion & retrieval |

---

<a id="tech-stack"></a>

## 🛠️ Technology Stack

<div align="center">

<table>
  <tr>
    <td align="center" width="50%">
      <h4>Backend</h4>
      <img src="https://skillicons.dev/icons?i=dotnet,cs" alt="Backend Technologies"/>
      <br/><sub>ASP.NET Core (.NET 10) · C# · SignalR · MediatR</sub>
    </td>
    <td align="center" width="50%">
      <h4>Frontend & Mobile</h4>
      <img src="https://skillicons.dev/icons?i=react,ts,js,flutter,dart" alt="Frontend Technologies"/>
      <br/><sub>React · TypeScript · JavaScript · Flutter · Dart</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <h4>AI & Machine Learning</h4>
      <img src="https://skillicons.dev/icons?i=python" alt="Python"/>
      <br/><sub>Python · AI Consumers · Knowledge Workers · LiveKit</sub>
    </td>
    <td align="center" width="50%">
      <h4>Databases & Messaging</h4>
      <img src="https://skillicons.dev/icons?i=redis,rabbitmq,neo4j" alt="Infrastructure Technologies"/>
      <br/><sub>SQL Server · Redis · RabbitMQ · Neo4j</sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <h4>DevOps & Infrastructure</h4>
      <img src="https://skillicons.dev/icons?i=docker,aws,githubactions,nginx,git" alt="DevOps Technologies"/>
      <br/><sub>Docker · AWS · GitHub Actions · Nginx · Git</sub>
    </td>
  </tr>
</table>

</div>

---

<a id="security"></a>

## 🔐 Security & Reliability

| Layer | Mechanism |
| :--- | :--- |
| 🔑 **Authentication** | JWT-based authentication |
| 🛡️ **Authorization** | Role-based & centralized permission-based access control |
| 🏢 **Tenant Isolation** | Strict company-scoped data boundaries |
| 🪝 **Webhook Integrity** | HMAC signature verification for external events |
| 🧠 **AI Guardrails** | Permission-scoped knowledge retrieval (users only query what they can access) |
| ⚡ **Resilience** | Async queuing via RabbitMQ + real-time delivery via SignalR |

*Backed by secure configuration management, protected secrets, and controlled external integration access.*

---

<a id="quick-start"></a>

## 🐳 Quick Start

SynTrace orchestrates all backend services, databases, and messaging infrastructure with **Docker Compose**.

**Prerequisites:** `Git` · `Docker Desktop / Engine` · `Docker Compose` · External integration credentials & AI config.

```bash
# 1. Clone the repository
git clone [https://github.com/zienab-amr/SynTrace.git](https://github.com/zienab-amr/SynTrace.git)
cd SynTrace

# 2. Configure environment variables
cp .env.example .env
# Fill in database settings, integration credentials, and AI service endpoints

# 3. Build and launch all services
docker compose up -d --build

# 4. Verify running containers
docker compose ps
```

> ⚠️ **Security Note:** Never commit real credentials, API keys, or production secrets to version control.

### 🌐 Local Service Endpoints

| Service | Local Port | Purpose |
| :--- | :---: | :--- |
| **Backend API** | `8081` | ASP.NET Core REST API & SignalR Hubs |
| **RabbitMQ Management** | `15672` | Message broker dashboard & queues |
| **Neo4j Browser** | `7474` | Visual knowledge graph explorer |
| **Neo4j Bolt** | `7687` | Graph database protocol endpoint |

*Frontend web and mobile app access depend on their configured development or deployment environments.*

<details>
<summary><b>📁 View Repository Structure</b></summary>
<br/>

```text
SynTrace/
├── .github/workflows/      # CI/CD pipelines
├── assets/                 # README visuals & SVG animations
├── backend/                # ASP.NET Core (.NET 10) Clean Architecture
│   ├── Domain/
│   ├── Application/
│   ├── Infrastructure/
│   └── API/
├── ai-service/             # Python AI services
│   ├── consumer/
│   └── knowledge-worker/
├── frontend/web/           # React + TypeScript web application
├── mobile/                 # Flutter mobile application
├── nginx/                  # Reverse proxy configuration
├── security/               # Security-related resources
├── docker-compose.yml      # Full-stack container orchestration
├── .env.example            # Environment variable template
└── .gitignore
```

*Folder descriptions represent logical components; internal structure may evolve as development continues.*

</details>

---

## 🚧 Roadmap & Development Status

- [x] Core backend architecture (Clean Architecture + CQRS + MediatR)
- [x] Multi-tenant authorization & permission-scoped access
- [ ] AI knowledge processing & graph enrichment enhancements
- [ ] React web & Flutter mobile experience
- [ ] Real-time SignalR workflows
- [ ] LiveKit meeting intelligence & conflict flagging for human review

> *SynTrace is actively evolving — adjust checkboxes above to reflect current milestones.*

---

## 👥 The Team & Project Snapshot

<table>
  <tr>
    <td width="55%" valign="top">
      <h4>👥 Engineering Areas</h4>
      <ul>
        <li><b>⚙️ Backend & DevOps:</b> Architecture, APIs, integrations, infrastructure & deployment</li>
        <li><b>🧠 AI Engineering:</b> AI services, knowledge processing & intelligent retrieval</li>
        <li><b>🌐 Web Development:</b> React web application & user experience</li>
        <li><b>📱 Mobile Development:</b> Flutter application & mobile experience</li>
      </ul>
    </td>
    <td width="45%" valign="top">
      <h4>📌 Quick Spec</h4>
      <ul>
        <li><b>Category:</b> AI Software Engineering Platform</li>
        <li><b>Backend:</b> ASP.NET Core / .NET 10</li>
        <li><b>Clients:</b> React (Web) · Flutter (Mobile)</li>
        <li><b>AI Engine:</b> Python</li>
        <li><b>Data:</b> SQL Server · Neo4j · Redis · RabbitMQ</li>
        <li><b>Deploy:</b> Docker + AWS</li>
      </ul>
    </td>
  </tr>
</table>

---

<div align="center">

### 💡 Engineering is more than writing code — it's understanding how everything connects.

**SynTrace — Bringing Your Software Project's Knowledge Together.**

<br/>

<a href="https://github.com/zienab-amr/SynTrace">
  <img src="https://img.shields.io/badge/⭐%20Star%20SynTrace%20on%20GitHub-181717?style=for-the-badge&logo=github&logoColor=white" alt="Star SynTrace on GitHub"/>
</a>

<br/><br/>

<img src="https://capsule-render.vercel.app/api?type=waving&color=0:071B33,50:087E8B,100:16B8A6&height=120&section=footer&animation=twinkling" width="100%" alt="Footer"/>

</div>
