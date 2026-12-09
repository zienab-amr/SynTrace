::: {align="center"}
`<img src="frontend/web/public/assets/syntrace-mark.webp" alt="SynTrace Logo" width="120" />`{=html}

```{=html}
<h1>
```
SynTrace
```{=html}
</h1>
```
```{=html}
<p>
```
`<strong>`{=html}AI-Powered Software Engineering Intelligence
Platform`</strong>`{=html}
```{=html}
</p>
```
```{=html}
<p>
```
Turn your team's engineering activity into connected knowledge,
actionable insights, and smarter decisions.
```{=html}
</p>
```
```{=html}
<p>
```
`<a href="https://github.com/zienab-amr/SynTrace">`{=html}Repository`</a>`{=html}
·
`<a href="https://github.com/zienab-amr/SynTrace/issues">`{=html}Report
an Issue`</a>`{=html}
```{=html}
</p>
```
:::

------------------------------------------------------------------------

## Overview

SynTrace is an intelligent platform designed to connect the information
distributed across a software team's engineering workflow.

It brings together project activity, source-code context, requirements,
and team knowledge to help teams understand what is happening across
their projects and make better-informed decisions.

Instead of treating every tool as an isolated source of information,
SynTrace builds a connected view of the software project and makes that
context available through an AI-powered assistant called **Jarvis**.

## Why SynTrace?

Software teams often work across multiple tools:

-   Project tasks and discussions live in Jira.
-   Code changes and development activity live in GitHub.
-   Requirements and technical knowledge are spread across documents.
-   Important decisions and context can be shared during team
    discussions.

This information is valuable, but it is difficult to understand as one
complete picture.

SynTrace aims to bridge that gap by connecting these sources, organizing
their relationships, and making project knowledge easier to explore.

## Core Capabilities

### AI Engineering Assistant --- Jarvis

Ask questions about your project and get responses grounded in the
knowledge available to SynTrace.

Jarvis is designed to use connected project context rather than treating
every question as an isolated prompt.

### Jira Integration

Connect Jira project information with the SynTrace knowledge layer.

The integration supports bringing project-management context into the
platform, including relevant work items and their relationships.

### GitHub Integration

Connect repository activity and development context to the wider project
picture.

This helps relate implementation activity to project work and other
available engineering knowledge.

### Connected Knowledge Graph

SynTrace uses **Neo4j** to represent relationships between project
knowledge.

The graph-based approach helps connect information from different
sources and supports context-aware retrieval.

### Multi-Tenant Platform

The backend is designed around company-level data isolation and
employee-aware access.

Tenant ownership and authorization rules are applied throughout the
relevant application flows.

### Real-Time Communication

The platform uses **SignalR** for real-time application updates and
**RabbitMQ** for asynchronous processing workflows.

### Meeting Intelligence --- In Progress

SynTrace is being extended toward meeting-aware project intelligence,
with a workflow intended to connect meeting discussions and
transcription context to the team's existing project knowledge.

This capability is under development and should not be considered a
completed production feature.

------------------------------------------------------------------------

## Architecture

SynTrace follows a modular architecture built around a .NET backend, web
and mobile clients, and separate AI processing services.

``` mermaid
flowchart TB
    Users[Team Members]
    Web[React Web Application]
    Mobile[Flutter Mobile Application]

    API[ASP.NET Core API]
    SQL[(SQL Server)]
    Redis[(Redis)]
    Neo[(Neo4j Knowledge Graph)]
    MQ[(RabbitMQ)]

    AI[AI Service]
    Consumer[AI Consumer]
    Worker[Knowledge Worker]
    LLM[Embedding / LLM Runtime]

    Jira[Jira]
    GitHub[GitHub]

    Users --> Web
    Users --> Mobile
    Web --> API
    Mobile --> API

    API --> SQL
    API --> Redis
    API --> Neo
    API --> MQ

    Jira <--> API
    GitHub <--> API

    MQ --> Consumer
    Consumer --> AI
    Consumer --> Worker
    Worker --> Neo
    AI --> LLM
```

### Architectural Approach

The backend is organized using **Clean Architecture** principles and
**CQRS** with MediatR.

The system separates application responsibilities and infrastructure
concerns while supporting integrations, background processing, and
tenant-aware access.

------------------------------------------------------------------------

## Technology Stack

  -----------------------------------------------------------------------
  Area                                Technologies
  ----------------------------------- -----------------------------------
  Backend                             C#, .NET 10, ASP.NET Core Web API

  Application Architecture            Clean Architecture, CQRS, MediatR

  Web Application                     React

  Mobile Application                  Flutter

  Relational Database                 SQL Server

  Knowledge Graph                     Neo4j

  Cache                               Redis

  Message Broker                      RabbitMQ

  Real-Time Updates                   SignalR

  AI Services                         Python

  AI / Retrieval Infrastructure       Ollama, embeddings, knowledge
                                      processing

  Integrations                        Jira, GitHub

  Containers                          Docker

  API Exploration                     Scalar

  Logging                             Serilog

  CI/CD                               GitHub Actions
  -----------------------------------------------------------------------

------------------------------------------------------------------------

## Repository Structure

The repository contains the platform's application and service
components. The structure below is a high-level guide; individual
folders may evolve as implementation progresses.

``` text
SynTrace/
├── backend/              # ASP.NET Core backend
├── frontend/
│   └── web/              # React web application
├── mobile/               # Flutter application
├── ai-service/           # AI service components
├── ai-consumer/          # Asynchronous AI processing
├── ai-knowledge-worker/  # Knowledge ingestion and processing
├── docker-compose.yml
└── README.md
```

------------------------------------------------------------------------

## Getting Started

### Prerequisites

Before running the platform locally, make sure you have the required
tools installed:

-   .NET SDK 10
-   Docker and Docker Compose
-   Node.js and npm
-   Flutter SDK (for the mobile application)
-   Python (for AI services)

Some services may also require provider credentials and environment
configuration.

### Configuration

Configure the environment variables required by the services you intend
to run.

Do not commit secrets, access tokens, API keys, database passwords, or
private credentials to the repository.

Typical configuration areas include:

-   SQL Server connection settings
-   Redis connection settings
-   Neo4j connection settings
-   RabbitMQ connection settings
-   Jira and GitHub integration credentials
-   AI service configuration
-   LiveKit configuration, when working on the meeting feature

Use the environment example files available in the repository as the
source of truth for the current configuration.

### Run with Docker

From the repository root, start the services defined in the Compose
configuration:

``` bash
docker compose up --build
```

To run the services in the background:

``` bash
docker compose up --build -d
```

To inspect running containers:

``` bash
docker compose ps
```

To follow service logs:

``` bash
docker compose logs -f
```

The exact services and exposed ports depend on the current Compose
configuration and environment settings.

------------------------------------------------------------------------

## Development Principles

SynTrace is developed with an emphasis on:

-   **Separation of concerns:** keeping business logic independent from
    infrastructure details.
-   **Maintainability:** organizing the backend into clear application
    boundaries.
-   **Tenant isolation:** ensuring company data is accessed within the
    correct tenant context.
-   **Asynchronous processing:** using message-driven workflows for
    background operations.
-   **Integration-driven context:** connecting engineering information
    across external tools.
-   **Incremental delivery:** implementing and validating capabilities
    in manageable stages.

## Project Status

SynTrace is actively under development.

Core platform areas include the backend, web and mobile applications,
external integrations, and AI knowledge-processing components.
Capabilities and implementation status may change as development
continues.

Meeting intelligence is an evolving part of the platform and is not
presented here as a completed feature.

------------------------------------------------------------------------

## Team

SynTrace is developed as a collaborative graduation project, with
responsibilities across backend and DevOps, frontend and mobile
development, and AI development.

## Contributing

This repository is maintained by the SynTrace project team.

If you are a team collaborator, please follow the project's agreed
workflow:

1.  Work on the branch assigned to your task.
2.  Keep changes focused and related to the task.
3.  Validate your changes before submitting them.
4.  Coordinate integration with the team.

For bugs or suggestions, use the repository's issue tracker.

## License

No license is specified in this repository unless a `LICENSE` file is
added. All rights remain with the respective copyright holders.

------------------------------------------------------------------------

::: {align="center"}
`<strong>`{=html}SynTrace --- Connecting engineering activity with
engineering intelligence.`</strong>`{=html}
:::
