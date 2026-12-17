import { assetUrl } from '../../lib/assetUrl.js';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import ThemeToggle from '../common/ThemeToggle.jsx';
import { useAuth } from '../../context/AuthContext.jsx';
import { sessionScope } from '../../lib/sessionScope.js';
import { navigate } from '../../router/router.jsx';
import ChatPage from '../Chat/ChatPage.jsx';
import MeetingAI from './MeetingAI.jsx';
import MeetingsCenter from '../../features/meetings/MeetingsCenter.jsx';
import MeetingNotesPage from './pages/MeetingNotesPage.jsx';
import { getWorkspaceSnapshot, getKnowledgeSources, createProject, updateProject, createClient, updateClient, createEmployee, getCompanyRoles, createMeetingNote, addKnowledgeSourceVersion, deleteKnowledgeSource, getKnowledgeSource, retryKnowledgeExtraction, reviewKnowledgeSource, uploadMeetingNote, linkKnowledgeSourceProject, KNOWLEDGE_SNAPSHOT_CAP, setProjectMember, mapProjectJira } from '../../services/workspaceService.js';
import { connectPersonalJira, disconnectPersonalJira, connectPersonalGitHub, disconnectPersonalGitHub, getPersonalIdentities, authorizeCompanyGitHub, connectJira, getPendingJiraSites, completeJiraConnection, startJiraSync, connectGitHub, getGitHubPending, completeGitHubConnection, getGitHubRepositories, getGitHubProjectStatus, mapGitHubRepository, unmapGitHubRepository, syncGitHubProject } from '../../integrations/integrationService.js';
import WorkspaceCreateDialog from './WorkspaceCreateDialog.jsx';
import IntegrationHub from '../../integrations/IntegrationHub.jsx';
import './workspace-dashboard.css';
import './pages/workspace-pages.css';
import './workspace-motion.css';
import './workspace-responsive.css';
import WorkspaceIcon from './common/WorkspaceIcon.jsx';
import KnowledgeGraphGatewayPage from './pages/KnowledgeGraph/KnowledgeGraphGatewayPage.jsx';
import NotificationBell from '../../features/notifications/NotificationBell.jsx';
import NotificationCenterPage from '../../features/notifications/NotificationCenterPage.jsx';
import { vetAuthorizationUrl } from '../../lib/oauth.js';
import { ForbiddenState, LoadingState } from '../common/StateViews.jsx';
import TraceabilityPage from '../../features/traceability/TraceabilityPage.jsx';
import JiraWritePage from '../../features/jirawrite/JiraWritePage.jsx';
import TasksPage from '../../features/tasks/TasksPage.jsx';
import useDashboardStatistics from '../../features/tasks/useDashboardStatistics.js';
import DashboardPage from './pages/Dashboard/DashboardPage.jsx';
import OnboardingPanel from '../../features/onboarding/OnboardingPanel.jsx';
import ProjectsPage from './pages/Projects/ProjectsPage.jsx';
import EmployeeManageDialog from './EmployeeManageDialog.jsx';
import RolesPermissionsPage from './pages/Roles/RolesPermissionsPage.jsx';
import AuditPage from './pages/Audit/AuditPage.jsx';
import { usePermissions } from '../../context/PermissionsContext.jsx';
import { PK, sourceCapabilities } from '../../config/permissionKeys.js';
import ProjectManageDialog from './ProjectManageDialog.jsx';
import ClientsPage from './pages/Clients/ClientsPage.jsx';
import TeamPage from './pages/Team/TeamPage.jsx';
import KnowledgePage from './pages/Knowledge/KnowledgePage.jsx';
import KnowledgeSourceDetailDialog from './pages/Knowledge/Details/KnowledgeSourceDetailDialog.jsx';
import JarvisCompanion from '../Jarvis/JarvisCompanion.jsx';
import './workspace-scroll-fix.css';
import { ProfilePage, SettingsPage } from './pages/Account/AccountPages.jsx';
const Icon = WorkspaceIcon;


function initialsFor(user) {
  const value = user?.name || user?.email?.split('@')[0] || 'ST';
  return value.split(/[\s._-]+/).filter(Boolean).slice(0, 2).map((part) => part[0]).join('').toUpperCase();
}

function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function projectIdOf(project) { return String(read(project, 'projectId', 'ProjectId') ?? read(project, 'id', 'Id') ?? ''); }
function clientIdOf(client) { return String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? ''); }
function sourceIdOf(source) { return String(read(source, 'id', 'Id') ?? ''); }
function sourceKind(source) { return String(read(source, 'kind', 'Kind') ?? 'Knowledge source'); }
function sourceStatus(source) { return String(read(source, 'status', 'Status') ?? 'Unknown'); }
function projectLabel(project) { return read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name') || projectIdOf(project); }
function clientLabel(client) { return read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || clientIdOf(client); }
function toneForIndex(index) { return ['blue', 'mint', 'amber'][index % 3]; }
function formatDate(value) {
  if (!value) return 'Date not supplied';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? 'Date not supplied' : date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
}
function statusText(value) {
  if (!value) return 'Unknown';
  return String(value).replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' ');
}

const unwrapProject = (payload) => payload?.data ?? payload?.result ?? payload ?? {};

export default function WorkspacePlaceholder() {
  const { user, logout, updateProfile } = useAuth();
  const permissions0 = usePermissions();
  const dashboardStats = useDashboardStatistics(permissions0.can(PK.Dashboard.Read));
  const permissions = permissions0;
  const [activeView, setActiveView] = useState('overview');
  const [jarvisState, setJarvisState] = useState('idle');
  const jarvisReturnView = useRef('overview');
  const [activeNav, setActiveNav] = useState('overview');
  const [sidebarVisible, setSidebarVisible] = useState(true);
  const [query, setQuery] = useState('');
  const [profileOpen, setProfileOpen] = useState(false);
  const [profileMounted, setProfileMounted] = useState(false);
  const [profileClosing, setProfileClosing] = useState(false);
  const [profileEditOpen, setProfileEditOpen] = useState(false);
  const [profileSaving, setProfileSaving] = useState(false);
  const [profileError, setProfileError] = useState('');
  const [profileDraft, setProfileDraft] = useState({ firstName: '', lastName: '', phoneNumber: '' });
  const [profileAvatar, setProfileAvatar] = useState('');
  const [createOpen, setCreateOpen] = useState(false);
  const [createMode, setCreateMode] = useState('');
  const [editingRecord, setEditingRecord] = useState(null);
  const [managedEmployee, setManagedEmployee] = useState(null);
  const [managedProject, setManagedProject] = useState(null);
  const [companyRoles, setCompanyRoles] = useState([]);
  const [creating, setCreating] = useState(false);
  const [jiraSyncing, setJiraSyncing] = useState(false);
  const [jiraPending, setJiraPending] = useState(null);
  const [githubPending, setGithubPending] = useState(null);
  const [personalBusy, setPersonalBusy] = useState('');
  const [knowledgeFilters, setKnowledgeFilters] = useState({ kind: '', status: '', meetingMode: '', meetingSourceType: '', meetingFrom: '', meetingTo: '' });
  const [githubMapOpen, setGithubMapOpen] = useState(false);
  const [githubRepositories, setGithubRepositories] = useState([]);
  const [githubProjectId, setGithubProjectId] = useState('');
  const [githubRepositoryId, setGithubRepositoryId] = useState('');
  const [githubProjectStatus, setGithubProjectStatus] = useState(null);
  const [githubBusy, setGithubBusy] = useState(false);
  const [githubLoading, setGithubLoading] = useState(false);
  const [meetingDetail, setMeetingDetail] = useState(null);
  const [meetingDetailLoading, setMeetingDetailLoading] = useState(false);
  const [meetingDetailError, setMeetingDetailError] = useState('');
  const [meetingRetrying, setMeetingRetrying] = useState(false);
  const [meetingDeleting, setMeetingDeleting] = useState(false);
  const [meetingReviewing, setMeetingReviewing] = useState(false);
  const [meetingEvidenceDecisions, setMeetingEvidenceDecisions] = useState({});
  const [toast, setToast] = useState('');
  const [knowledgePageSources, setKnowledgePageSources] = useState([]);
  const [meetingNoteSources, setMeetingNoteSources] = useState([]);
  const [meetingNotesLoading, setMeetingNotesLoading] = useState(false);
  const [meetingNotesError, setMeetingNotesError] = useState('');
  const [snapshot, setSnapshot] = useState({ projects: [], clients: [], employees: [], knowledgeSources: [], jiraStatus: { connected: null }, githubStatus: { connected: null }, personalIdentities: null, resourceStates: {}, resourceErrors: {}, failures: [] });
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState('');
  const searchRef = useRef(null);
  const graphSearchRef = useRef(null);
  const [graphQuery, setGraphQuery] = useState('');
  const workspaceScrollRef = useRef(null);

  useEffect(() => {
    if (profileOpen) {
      setProfileMounted(true);
      setProfileClosing(false);
      return undefined;
    }
    if (!profileMounted) return undefined;
    setProfileClosing(true);
    const timer = window.setTimeout(() => {
      setProfileMounted(false);
      setProfileClosing(false);
    }, 190);
    return () => window.clearTimeout(timer);
  }, [profileOpen, profileMounted]);

  const projects = snapshot.projects;
  const clients = snapshot.clients;
  const employees = snapshot.employees;
  const knowledgeSources = snapshot.knowledgeSources;
  const jiraStatus = snapshot.jiraStatus;
  const githubStatus = snapshot.githubStatus || { connected: null };
  const personalIdentities = snapshot.personalIdentities || null;
  const resourceStates = snapshot.resourceStates || {};
  const resourceErrors = snapshot.resourceErrors || {};
  const projectById = useMemo(() => new Map(projects.map((project) => [projectIdOf(project), project])), [projects]);
  const clientById = useMemo(() => new Map(clients.map((client) => [clientIdOf(client), client])), [clients]);
  const meetingNotes = useMemo(() => knowledgeSources.filter((source) => sourceKind(source).replace(/[_\s-]/g, '').toLowerCase() === 'meetingnotes'), [knowledgeSources]);
  const projectSourceCounts = useMemo(() => {
    const map = new Map();
    knowledgeSources.forEach((source) => {
      const id = String(read(source, 'projectId', 'ProjectId') || '');
      if (id) map.set(id, (map.get(id) || 0) + 1);
    });
    return map;
  }, [knowledgeSources]);

  const displayName = user?.name || user?.email?.split('@')[0] || 'Workspace member';
  const profileAvatarKey = `st-profile-photo:${encodeURIComponent(String(user?.id || user?.email || 'current'))}`;
  const accountMotionKey = `st-account-motion:${encodeURIComponent(String(user?.id || user?.email || 'current'))}`;
  useEffect(() => {
    try { const saved = localStorage.getItem(profileAvatarKey) || ''; setProfileAvatar(/^data:image\/jpeg;base64,[A-Za-z0-9+/=]+$/.test(saved) && saved.length <= 900000 ? saved : ''); }
    catch { setProfileAvatar(''); }
  }, [profileAvatarKey]);
  useEffect(() => {
    try { document.documentElement.dataset.reducedMotion = localStorage.getItem(accountMotionKey) === 'true' ? 'true' : 'false'; }
    catch { document.documentElement.dataset.reducedMotion = 'false'; }
  }, [accountMotionKey]);
  const initials = initialsFor(user);
  // Display only: access decisions never use role names.
  const roleNames = permissions0.roles?.length ? permissions0.roles.map((role) => role.name) : (user?.roles || []);
  // Visibility follows effective permission keys (GET /api/permissions/me), never role names. The API still answers 403/404.
  const { can, canAny } = permissions;
  const meetingCaps = sourceCapabilities(can, 'MeetingNotes');
  const canReviewMeetingNotes = meetingCaps.canApprove;
  const canReadAnyKnowledge = ['Meetings', 'Documentation', 'Requirements'].some((module) => can(`${module}.ReadApproved`) || can(`${module}.ReadPending`));
  const canManageEmployees = canAny(PK.Employees.Update, PK.Employees.Delete, PK.Employees.AssignRoles);
  const orgIntegrationControls = { jiraCompany: can(PK.Jira.ManageCompanyConnection), githubCompany: can(PK.GitHub.ManageCompanyConnection), githubBindings: can(PK.GitHub.ManageBindings) };
  const showOrgIntegrations = orgIntegrationControls.jiraCompany || orgIntegrationControls.githubCompany || orgIntegrationControls.githubBindings;

  // A permission change (or a refused request) can make the open page unavailable: fall back to the dashboard.
  useEffect(() => {
    if (permissions.loading) return;
    const current = allNavItems.find((item) => item.id === activeView);
    if (current && !current.visible) { setActiveNav('overview'); setActiveView('overview'); }
  }); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    if ((activeView === 'audit') && !companyRoles.length && can(PK.Roles.Read)) getCompanyRoles().then(setCompanyRoles).catch(() => {});
  }, [activeView]); // eslint-disable-line react-hooks/exhaustive-deps
  // Permissions moved: drop cached lists and reload so stale data is never shown under new permissions.
  useEffect(() => {
    const onPermissionsChanged = () => { reloadWorkspace(); loadAllMeetingNotes(); };
    window.addEventListener('st:permissions-changed', onPermissionsChanged);
    return () => window.removeEventListener('st:permissions-changed', onPermissionsChanged);
  }); // eslint-disable-line react-hooks/exhaustive-deps

  const loadAllMeetingNotes = useCallback(async () => {
    setMeetingNotesLoading(true);
    setMeetingNotesError('');
    try {
      const allNotes = [];
      const pageSize = 100;
      let skip = 0;
      while (true) {
        const result = await getKnowledgeSources({ kind: 'MeetingNotes', skip, take: pageSize });
        const payload = result?.data ?? result?.result ?? result;
        const page = Array.isArray(payload) ? payload : payload?.items || payload?.sources || payload?.knowledgeSources || [];
        const noteRows = page.filter((source) => sourceKind(source).replace(/[\s_-]/g, '').toLowerCase() === 'meetingnotes');
        allNotes.push(...noteRows);
        if (page.length < pageSize) break;
        skip += page.length;
      }
      setMeetingNoteSources(allNotes);
    } catch (error) {
      setMeetingNotesError(error?.data?.detail || error?.data?.message || error?.message || 'Meeting notes could not be loaded.');
    } finally { setMeetingNotesLoading(false); }
  }, []);

  const reloadWorkspace = useCallback(async () => {
    setLoading(true);
    setLoadError('');
    try {
      const next = await getWorkspaceSnapshot();
      setSnapshot(next);
      setKnowledgePageSources(next.knowledgeSources);
      if (next.failures.length) setLoadError(next.failures.join(' · '));
    } catch (error) {
      setLoadError(error?.message || 'Could not load workspace data.');
    } finally { setLoading(false); }
  }, []);

  useEffect(() => {
    if (!permissions.loading && !permissions.failed) reloadWorkspace();
  }, [permissions.loading, permissions.failed, permissions.revision, reloadWorkspace]);

  useEffect(() => sessionScope.registerCache(() => {
    setActiveView('overview'); setActiveNav('overview'); setQuery('');
    setProfileOpen(false); setProfileMounted(false); setProfileClosing(false);
    setProfileEditOpen(false); setProfileSaving(false); setProfileError(''); setProfileDraft({ firstName: '', lastName: '', phoneNumber: '' });
    setCreateOpen(false); setCreateMode(''); setEditingRecord(null);
    setManagedEmployee(null); setManagedProject(null); setCompanyRoles([]);
    setCreating(false); setJiraSyncing(false); setJiraPending(null); setGithubPending(null); setPersonalBusy('');
    setKnowledgeFilters({ kind: '', status: '', meetingMode: '', meetingSourceType: '', meetingFrom: '', meetingTo: '' });
    setGithubMapOpen(false); setGithubRepositories([]); setGithubProjectId(''); setGithubRepositoryId('');
    setGithubProjectStatus(null); setGithubBusy(false); setGithubLoading(false);
    setMeetingDetail(null); setMeetingDetailLoading(false); setMeetingDetailError('');
    setMeetingRetrying(false); setMeetingDeleting(false); setMeetingReviewing(false); setMeetingEvidenceDecisions({});
    setKnowledgePageSources([]); setMeetingNoteSources([]); setMeetingNotesLoading(false); setMeetingNotesError('');
    setSnapshot({ projects: [], clients: [], employees: [], knowledgeSources: [], jiraStatus: { connected: null }, githubStatus: { connected: null }, personalIdentities: null, resourceStates: {}, resourceErrors: {}, failures: [] });
    setLoading(true); setLoadError(''); setToast('');
  }), []);

  useEffect(() => { if (activeView === 'meeting-notes') loadAllMeetingNotes(); }, [activeView, loadAllMeetingNotes]);

  // Refresh Knowledge Sources while the backend lifecycle is still processing.
  useEffect(() => {
    const hasActiveExtraction = knowledgePageSources.some((source) => ['pendingextraction', 'processing'].includes(sourceStatus(source).toLowerCase()));
    if (!hasActiveExtraction) return undefined;
    let alive = true;
    const timer = window.setInterval(async () => {
      try { const pollFilters = Object.fromEntries(Object.entries(knowledgeFilters).filter(([key, value]) => !['meetingToDate', 'meetingFromDate'].includes(key) && value)); const result = await getKnowledgeSources({ skip: 0, take: 100, ...pollFilters }); const payload = result?.data ?? result?.result ?? result; const rows = Array.isArray(payload) ? payload : payload?.items || payload?.sources || payload?.knowledgeSources || []; if (alive) setKnowledgePageSources(rows); } catch { /* Keep the last known state; manual refresh remains available. */ }
    }, 4000);
    return () => { alive = false; window.clearInterval(timer); };
  }, [knowledgePageSources, knowledgeFilters]);

  // Notification deep links: only allow-listed views the account can currently open.
  const deepLinkTarget = useRef({ items: [], open: () => {}, toast: () => {} });
  useEffect(() => { deepLinkTarget.current = { items: allNavItems, open: openNav, toast: setToast }; });
  useEffect(() => {
    const onOpenView = (event) => {
      const { items, open, toast } = deepLinkTarget.current;
      const target = items.find((item) => item.id === event.detail?.view);
      if (target?.visible) open(target); else toast('You no longer have access to that item.');
    };
    window.addEventListener('st:open-view', onOpenView);
    return () => window.removeEventListener('st:open-view', onOpenView);
  }, []);

  useEffect(() => {
    const onKeyDown = (event) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k') {
        event.preventDefault();
        if (activeView === 'graph') graphSearchRef.current?.focus();
        else searchRef.current?.focus();
      }
      if (event.key === 'Escape') { setProfileOpen(false); setCreateOpen(false); setProfileEditOpen(false); }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [activeView]);

  useEffect(() => {
    if (activeView !== 'overview') return undefined;
    const root = workspaceScrollRef.current;
    if (!root) return undefined;
    const targets = [...root.querySelectorAll('[data-st-reveal]')];
    const reduced = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
    if (reduced || !('IntersectionObserver' in window)) { targets.forEach((item) => item.classList.add('is-visible')); return undefined; }
    const observer = new IntersectionObserver((entries) => entries.forEach((entry) => { if (entry.isIntersecting) { entry.target.classList.add('is-visible'); observer.unobserve(entry.target); } }), { threshold: .12, rootMargin: '0px 0px -24px 0px' });
    targets.forEach((item) => observer.observe(item));
    return () => observer.disconnect();
  }, [activeView, loading, projects.length, knowledgeSources.length]);



  const openProfileEditor = () => {
    setProfileDraft({ firstName: user?.firstName || '', lastName: user?.lastName || '', phoneNumber: user?.phoneNumber || '' });
    setProfileError('');
    setProfileOpen(false);
    setProfileEditOpen(true);
  };
  const saveProfile = async (event) => {
    event.preventDefault();
    const firstName = profileDraft.firstName.trim();
    const lastName = profileDraft.lastName.trim();
    if (!firstName || !lastName) { setProfileError('First name and last name are required.'); return; }
    setProfileSaving(true); setProfileError('');
    try {
      await updateProfile({ firstName, lastName, phoneNumber: profileDraft.phoneNumber });
      setProfileEditOpen(false);
      setToast('Your profile was updated.');
    } catch (error) {
      setProfileError(error?.data?.detail || error?.data?.message || error?.message || 'Your profile could not be updated.');
    } finally { setProfileSaving(false); }
  };

  const handleProfilePhotoChange = async (file) => {
    if (!file || !['image/jpeg', 'image/png', 'image/webp'].includes(file.type)) throw new Error('Choose a JPG, PNG or WebP image.');
    if (file.size > 5 * 1024 * 1024) throw new Error('Choose an image smaller than 5 MB.');
    if (typeof createImageBitmap !== 'function') throw new Error('This browser cannot resize profile photos. Try a modern browser.');
    const bitmap = await createImageBitmap(file);
    try {
      if (bitmap.width * bitmap.height > 24_000_000) throw new Error('Choose a photo with fewer than 24 megapixels.');
      const maxSide = 640;
      const scale = Math.min(1, maxSide / Math.max(bitmap.width, bitmap.height));
      const canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(bitmap.width * scale));
      canvas.height = Math.max(1, Math.round(bitmap.height * scale));
      const context = canvas.getContext('2d');
      if (!context) throw new Error('Your browser could not process this image.');
      context.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      const photo = canvas.toDataURL('image/jpeg', 0.82);
      if (photo.length > 900_000) throw new Error('This image is still too large after compression. Choose a smaller image.');
      try { localStorage.setItem(profileAvatarKey, photo); }
      catch { throw new Error('Browser storage is full, so the photo could not be saved. Remove some site data and try again.'); }
      setProfileAvatar(photo);
      setToast('Profile photo saved in this browser.');
    } finally { bitmap.close?.(); }
  };
  const handleProfilePhotoRemove = () => {
    try { localStorage.removeItem(profileAvatarKey); }
    catch { setToast('The profile photo could not be removed from browser storage.'); return; }
    setProfileAvatar('');
    setToast('Profile photo removed.');
  };
  const handleSignOut = async () => { try { await logout(); } catch { /* Local credentials are cleared even when the API cannot confirm revocation. */ } finally { navigate('/login', { replace: true }); } };
  const allNavItems = [
    { id: 'overview', icon: 'grid', label: 'Dashboard', group: 'WORKSPACE', visible: can(PK.Dashboard.Read) },
    { id: 'projects', icon: 'folder', label: 'Projects', group: 'WORKSPACE', visible: can(PK.Projects.Read) },
    { id: 'clients', icon: 'users', label: 'Clients', group: 'WORKSPACE', visible: can(PK.Clients.Read) },
    { id: 'team', icon: 'users', label: 'Team', group: 'WORKSPACE', visible: can(PK.Employees.Read) },
    { id: 'knowledge', icon: 'book', label: 'Knowledge sources', group: 'WORKSPACE', visible: canReadAnyKnowledge },
    { id: 'meeting-notes', icon: 'calendar', label: 'Meeting notes', group: 'WORKSPACE', visible: can(PK.Meetings.ReadApproved) || can(PK.Meetings.ReadPending) },
    { id: 'graph', icon: 'graph', label: 'Knowledge Graph', group: 'WORKSPACE', visible: can(PK.KnowledgeGraph.Read) && can(PK.Projects.Read) },
    { id: 'notifications', icon: 'bell', label: 'Notifications', group: 'WORKSPACE', visible: can(PK.Notifications.Read) },
    { id: 'tasks', icon: 'check', label: 'Tasks & bugs', group: 'WORKSPACE', visible: canAny(PK.Tasks.Read, PK.Tasks.ReadOwn) },
    { id: 'traceability', icon: 'link', label: 'Traceability', group: 'WORKSPACE', visible: can(PK.KnowledgeGraph.Read) && can(PK.Requirements.ReadApproved) && can(PK.Projects.Read) },
    { id: 'jira-write', icon: 'plug', label: 'Jira Write', group: 'AI TOOLS', visible: can(PK.Assistant.Use) && canAny(PK.Jira.CreateIssues, PK.Jira.EditIssues, PK.Jira.AssignIssues, PK.Jira.AddComments, PK.Jira.TransitionIssues, PK.Jira.DeleteIssues) },
    { id: 'meetings', icon: 'calendar', label: 'Meeting AI', group: 'AI TOOLS', visible: can(PK.Meetings.UseAgent) || can(PK.Meetings.ReadApproved) || can(PK.Meetings.ReadPending) },
    { id: 'live-meetings', icon: 'calendar', label: 'Live meetings', group: 'AI TOOLS', visible: can(PK.Meetings.ManageLiveSessions) },
    { id: 'assistant', icon: 'chat', label: 'Jarvis', group: 'AI TOOLS', visible: can(PK.Assistant.Use) },
    { id: 'integrations', icon: 'plug', label: 'Integrations', group: 'MANAGE', visible: canAny(PK.Jira.Read, PK.Jira.ManageCompanyConnection, PK.Jira.ConnectPersonal, PK.GitHub.ReadActivity, PK.GitHub.ManageCompanyConnection, PK.GitHub.ConnectPersonal) },
    { id: 'roles', icon: 'users', label: 'Roles & permissions', group: 'MANAGE', visible: can(PK.Roles.Read) },
    { id: 'audit', icon: 'book', label: 'Audit log', group: 'MANAGE', visible: can(PK.Audit.Read) },
    { id: 'profile', icon: 'users', label: 'My profile', group: 'ACCOUNT', visible: true },
    { id: 'settings', icon: 'settings', label: 'Settings', group: 'ACCOUNT', visible: true },
  ];
  const navItems = allNavItems.filter((item) => item.visible);
  const openNav = (item) => {
    setActiveNav(item.id); setActiveView(item.id); setProfileOpen(false); setCreateOpen(false);
    setQuery('');
    if (window.matchMedia('(max-width: 760px)').matches) window.scrollTo({ top: 0, behavior: 'instant' });
  };
  const viewAllowed = {
    overview: can(PK.Dashboard.Read),
    projects: can(PK.Projects.Read),
    clients: can(PK.Clients.Read),
    team: can(PK.Employees.Read),
    knowledge: canReadAnyKnowledge,
    'meeting-notes': can(PK.Meetings.ReadApproved) || can(PK.Meetings.ReadPending),
    graph: can(PK.KnowledgeGraph.Read) && can(PK.Projects.Read),
    notifications: can(PK.Notifications.Read),
    tasks: canAny(PK.Tasks.Read, PK.Tasks.ReadOwn),
    traceability: can(PK.KnowledgeGraph.Read) && can(PK.Requirements.ReadApproved) && can(PK.Projects.Read),
    'jira-write': can(PK.Assistant.Use) && canAny(PK.Jira.CreateIssues, PK.Jira.EditIssues, PK.Jira.AssignIssues, PK.Jira.AddComments, PK.Jira.TransitionIssues, PK.Jira.DeleteIssues),
    meetings: can(PK.Meetings.UseAgent) || can(PK.Meetings.ReadApproved) || can(PK.Meetings.ReadPending),
    'live-meetings': can(PK.Meetings.ManageLiveSessions),
    assistant: can(PK.Assistant.Use),
    integrations: canAny(PK.Jira.Read, PK.Jira.ManageCompanyConnection, PK.Jira.ConnectPersonal, PK.GitHub.ReadActivity, PK.GitHub.ManageCompanyConnection, PK.GitHub.ConnectPersonal),
    roles: can(PK.Roles.Read),
    audit: can(PK.Audit.Read),
    profile: true,
    settings: true,
  };
  const openOAuthUrl = (response, provider) => {
    // Throws unless the URL is HTTPS on the provider's own host (see lib/oauth.js).
    window.location.assign(vetAuthorizationUrl(response, provider));
  };

  const handlePersonalConnect = async (provider) => {
    setPersonalBusy(provider);
    try { const response = provider === 'jira' ? await connectPersonalJira() : await connectPersonalGitHub(); openOAuthUrl(response, provider === 'jira' ? 'Jira' : 'GitHub'); }
    catch (error) { setToast(error?.data?.detail || error?.data?.message || error?.message || `Personal ${provider} connection could not start.`); setPersonalBusy(''); }
  };
  const handlePersonalDisconnect = async (provider) => {
    setPersonalBusy(provider);
    try { if (provider === 'jira') await disconnectPersonalJira(); else await disconnectPersonalGitHub(); const identities = await getPersonalIdentities(); setSnapshot((current) => ({ ...current, personalIdentities: identities })); setToast(`Personal ${provider} account disconnected.`); }
    catch (error) { setToast(error?.data?.detail || error?.data?.message || error?.message || `Personal ${provider} account could not be disconnected.`); }
    finally { setPersonalBusy(''); }
  };

  const handleJiraConnect = async () => {
    try {
      const response = await connectJira();
      openOAuthUrl(response, 'Jira');
    } catch (error) { setToast(error?.data?.detail || error?.data?.message || error.message || 'Jira connection could not start.'); }
  };

  const handleJiraSync = async () => {
    setJiraSyncing(true);
    try {
      await startJiraSync();
      setToast('Jira sync has been queued by the backend.');
      await reloadWorkspace();
    } catch (error) { setToast(error?.data?.detail || error?.data?.message || error.message || 'Jira sync could not be started.'); }
    finally { setJiraSyncing(false); }
  };

  const handleGitHubAuthorizeExisting = async () => {
    setGithubBusy(true);
    try { openOAuthUrl(await authorizeCompanyGitHub(), 'GitHub'); }
    catch (error) { setToast(error?.data?.detail || error?.data?.message || error?.message || 'Existing GitHub installation authorization could not start.'); setGithubBusy(false); }
  };

  const handleGitHubConnect = async () => {
    setGithubBusy(true);
    try {
      const response = await connectGitHub();
      openOAuthUrl(response, 'GitHub');
    } catch (error) { setToast(error?.data?.message || error?.message || 'GitHub connection could not start.'); }
    finally { setGithubBusy(false); }
  };

  const openGitHubMapping = async () => {
    setGithubMapOpen(true);
    setGithubLoading(true);
    setGithubProjectStatus(null);
    try {
      const repos = await getGitHubRepositories();
      setGithubRepositories(repos);
      const initialProject = githubProjectId || projects[0]?.projectId || projects[0]?.ProjectId || projects[0]?.id || projects[0]?.Id || '';
      setGithubProjectId(String(initialProject));
      if (initialProject) {
        const status = await getGitHubProjectStatus(String(initialProject));
        setGithubProjectStatus(status);
        setGithubRepositoryId(status?.repositoryId ? String(status.repositoryId) : '');
      }
    } catch (error) {
      setGithubRepositories([]);
      setToast(error?.data?.message || error?.message || 'GitHub repositories could not be loaded.');
    } finally { setGithubLoading(false); }
  };

  const handleGitHubProjectChange = async (projectId) => {
    setGithubProjectId(projectId);
    setGithubProjectStatus(null);
    setGithubRepositoryId('');
    if (!projectId) return;
    setGithubLoading(true);
    try {
      const status = await getGitHubProjectStatus(projectId);
      setGithubProjectStatus(status);
      setGithubRepositoryId(status?.repositoryId ? String(status.repositoryId) : '');
    } catch (error) { setToast(error?.data?.message || error?.message || 'Project GitHub status could not be loaded.'); }
    finally { setGithubLoading(false); }
  };

  const handleGitHubMap = async () => {
    if (!githubProjectId || !githubRepositoryId) return;
    setGithubBusy(true);
    try {
      await mapGitHubRepository(githubProjectId, Number(githubRepositoryId));
      setToast('GitHub repository mapped to the project. Use Sync now to request the first index.');
      setGithubProjectStatus(await getGitHubProjectStatus(githubProjectId));
      await reloadWorkspace();
    } catch (error) { setToast(error?.data?.message || error?.message || 'GitHub repository could not be mapped.'); }
    finally { setGithubBusy(false); }
  };

  const handleGitHubSync = async () => {
    if (!githubProjectId) return;
    setGithubBusy(true);
    try {
      await syncGitHubProject(githubProjectId);
      setToast('GitHub project synchronization has been queued.');
      setGithubProjectStatus(await getGitHubProjectStatus(githubProjectId));
    } catch (error) { setToast(error?.data?.message || error?.message || 'GitHub synchronization could not be started.'); }
    finally { setGithubBusy(false); }
  };

  const handleGitHubUnmap = async () => {
    if (!githubProjectId) return;
    setGithubBusy(true);
    try {
      await unmapGitHubRepository(githubProjectId);
      setGithubRepositoryId('');
      setGithubProjectStatus(await getGitHubProjectStatus(githubProjectId));
      setToast('GitHub repository unlinked from the project.');
      await reloadWorkspace();
    } catch (error) { setToast(error?.data?.message || error?.message || 'GitHub repository could not be unlinked.'); }
    finally { setGithubBusy(false); }
  };

  const handleGitHubComplete = async () => {
    if (!githubPending?.completionId || (githubPending.kind !== 'employee' && !githubPending.selectedInstallationId)) return;
    setGithubPending((current) => ({ ...current, submitting: true, error: '' }));
    try {
      await completeGitHubConnection({ completionId: githubPending.completionId, installationId: githubPending.kind === 'employee' ? null : Number(githubPending.selectedInstallationId) });
      setGithubPending(null);
      setToast(githubPending.kind === 'employee' ? 'Personal GitHub account connected.' : 'GitHub App connected successfully. You can now map repositories to projects.');
      await reloadWorkspace();
    } catch (error) {
      setGithubPending((current) => current ? { ...current, submitting: false, error: error?.data?.message || error?.message || 'GitHub installation could not be completed.' } : current);
    }
  };

  const handleOpenMeetingNote = async (note) => {
    const id = sourceIdOf(note);
    if (!id) return;
    setMeetingDetail({ source: note, sourceText: '', evidence: [] });
    setMeetingDetailError('');
    setMeetingDetailLoading(true);
    try {
      const detail = await getKnowledgeSource(id, read(note, 'version', 'Version'));
      setMeetingDetail(detail);
      const evidence = detail?.evidence || detail?.Evidence || [];
      setMeetingEvidenceDecisions(Object.fromEntries(evidence.map((item) => [item.id || item.Id, String(item.decision || item.Decision).toLowerCase() === 'approved'])));
    } catch (error) { setMeetingDetailError(error?.data?.detail || error?.data?.message || error?.message || 'Meeting note could not be loaded.'); }
    finally { setMeetingDetailLoading(false); }
  };

  const handleRefreshMeetingNote = async () => {
    const source = meetingDetail?.source || meetingDetail?.Source || meetingDetail;
    const id = read(source, 'id', 'Id');
    if (!id) return;
    setMeetingDetailLoading(true);
    setMeetingDetailError('');
    try {
      const detail = await getKnowledgeSource(id);
      setMeetingDetail(detail);
      const evidence = detail?.evidence || detail?.Evidence || [];
      setMeetingEvidenceDecisions(Object.fromEntries(evidence.map((item) => [item.id || item.Id, String(item.decision || item.Decision).toLowerCase() === 'approved'])));
      await loadAllMeetingNotes();
    } catch (error) { setMeetingDetailError(error?.data?.detail || error?.data?.message || error?.message || 'Meeting note could not be refreshed.'); }
    finally { setMeetingDetailLoading(false); }
  };

  const handleDeleteMeetingNote = async () => {
    const source = meetingDetail?.source || meetingDetail?.Source || meetingDetail;
    const id = read(source, 'id', 'Id');
    const title = read(source, 'title', 'Title') || 'this meeting note';
    if (!id || meetingDeleting) return;
    if (!window.confirm(`Withdraw \"${title}\" and its published results? This action cannot be undone from this screen.`)) return;
    setMeetingDeleting(true);
    setMeetingDetailError('');
    try {
      await deleteKnowledgeSource(id);
      setMeetingDetail(null);
      setToast('Meeting note withdrawn successfully.');
      await reloadWorkspace();
      await loadAllMeetingNotes();
    } catch (error) { setMeetingDetailError(error?.data?.detail || error?.data?.message || error?.message || 'Meeting note could not be deleted.'); }
    finally { setMeetingDeleting(false); }
  };

  const startMeetingVersion = () => {
    if (!meetingDetail) return;
    setEditingRecord(meetingDetail);
    setMeetingDetail(null);
    setCreateMode('meetingVersion');
  };

  const handleRetryMeetingNote = async () => {
    const source = meetingDetail?.source || meetingDetail?.Source || meetingDetail;
    const id = read(source, 'id', 'Id');
    const version = read(source, 'version', 'Version');
    if (!id || !version) return;
    setMeetingRetrying(true);
    try {
      await retryKnowledgeExtraction(id, version);
      setToast('AI extraction retry has been queued for this meeting note.');
      const detail = await getKnowledgeSource(id, version);
      setMeetingDetail(detail);
      await reloadWorkspace();
      await loadAllMeetingNotes();
    } catch (error) { setMeetingDetailError(error?.data?.detail || error?.data?.message || error?.message || 'AI extraction could not be retried.'); }
    finally { setMeetingRetrying(false); }
  };

  const handleReviewMeetingNote = async () => {
    const source = meetingDetail?.source || meetingDetail?.Source || meetingDetail;
    const id = read(source, 'id', 'Id');
    const version = read(source, 'version', 'Version');
    const evidence = meetingDetail?.evidence || meetingDetail?.Evidence || [];
    if (!id || !version || !evidence.length) return;
    const decisions = evidence.map((item) => ({ id: item.id || item.Id, approve: Boolean(meetingEvidenceDecisions[item.id || item.Id]) }));
    if (!decisions.some((item) => item.approve)) {
      setMeetingDetailError('Approve at least one extracted item before publishing.');
      return;
    }
    setMeetingReviewing(true);
    setMeetingDetailError('');
    try {
      await reviewKnowledgeSource(id, version, decisions, true);
      const detail = await getKnowledgeSource(id, version);
      setMeetingDetail(detail);
      setToast('Meeting evidence reviewed and published to the project knowledge base.');
      await reloadWorkspace();
      await loadAllMeetingNotes();
    } catch (error) { setMeetingDetailError(error?.data?.detail || error?.data?.message || error?.message || 'Meeting review could not be saved.'); }
    finally { setMeetingReviewing(false); }
  };

  const handleLinkMeetingProject = async (projectId) => {
    const source = meetingDetail?.source || meetingDetail?.Source || meetingDetail;
    const sourceId = read(source, 'id', 'Id');
    if (!sourceId) { setToast('The meeting note ID is missing. Refresh the note and try again.'); return; }
    try {
      await linkKnowledgeSourceProject(sourceId, projectId);
      setToast('Meeting note linked to the project. Review it again to publish under the project.');
      await loadAllMeetingNotes();
      setMeetingDetail(await getKnowledgeSource(sourceId));
    } catch (error) { setToast(error?.data?.detail || error?.data?.message || error?.message || 'The note could not be linked to the project.'); }
  };

  const handleCreateResource = async (values) => {
    setCreating(true);
    try {
      if (createMode === 'client' || createMode === 'clientEdit') {
        const payload = { clientName: values.clientName.trim(), email: values.email.trim() || null, phoneNumber: values.phoneNumber.trim() || null, status: Number(values.clientStatus) };
        if (createMode === 'clientEdit') {
          const clientId = String(read(editingRecord, 'clientId', 'ClientId') || read(editingRecord, 'id', 'Id') || '');
          await updateClient(clientId, payload);
          setToast('Client updated successfully.');
        } else {
          await createClient(payload);
          setToast('Client created successfully.');
        }
      } else if (createMode === 'employee') {
        await createEmployee({ firstName: values.firstName.trim(), lastName: values.lastName.trim(), email: values.employeeEmail.trim().toLowerCase(), phoneNumber: values.employeePhone.trim() || null, password: values.password, roleIds: values.roleIds });
        setToast('Employee created successfully.');
      } else if (createMode === 'project') {
        const created = await createProject({ clientId: values.clientId, name: values.name.trim(), description: values.description.trim() || null });
        const newProjectId = String(read(unwrapProject(created), 'projectId', 'ProjectId') ?? '');
        // Optional setup runs only after the project exists; every step is independent so one failure never hides the others.
        const steps = [];
        if (newProjectId) {
          (values.team || []).forEach((member) => steps.push(['team member', () => setProjectMember(newProjectId, member.employeeId, member.role)]));
          if (values.jiraProjectId) steps.push(['Jira mapping', () => mapProjectJira(newProjectId, values.jiraProjectId)]);
          if (values.githubRepositoryId) steps.push(['GitHub repository', () => mapGitHubRepository(newProjectId, Number(values.githubRepositoryId))]);
        } else if ((values.team || []).length || values.jiraProjectId || values.githubRepositoryId) {
          steps.push(['project setup', () => Promise.reject(new Error('The server did not return the new project ID.'))]);
        }
        const failed = [];
        for (const [label, run] of steps) { try { await run(); } catch (error) { failed.push(`${label} (${error?.data?.detail || error?.data?.message || error?.message || 'failed'})`); } }
        setToast(failed.length ? `Project created, but some setup failed: ${failed.join('; ')}. Finish from the project's Team dialog.` : 'Project created successfully.');
      } else if (createMode === 'projectEdit') {
        const projectId = projectIdOf(editingRecord);
        await updateProject(projectId, { name: values.name.trim(), description: values.description.trim() || null, status: Number(values.projectStatus) });
        setToast('Project updated successfully.');
      } else if (createMode === 'meetingVersion') {
        const source = editingRecord?.source || editingRecord?.Source || editingRecord;
        const sourceId = read(source, 'id', 'Id');
        if (!sourceId) throw new Error('The meeting note ID is missing. Refresh the note and try again.');
        await addKnowledgeSourceVersion(sourceId, {
          expectedVersion: Number(values.expectedVersion), title: values.title.trim(), text: values.text.trim(),
          meetingMode: values.meetingMode, meetingAt: new Date(values.meetingAt).toISOString(), meetingSourceType: values.meetingSourceType,
        });
        setToast('A new meeting source version was saved.');
      } else if (createMode === 'meeting') {
        const meetingFields = {
          clientId: values.clientId, projectId: values.projectId || null, kind: 'MeetingNotes', title: values.title.trim(),
          meetingMode: values.meetingMode, meetingAt: new Date(values.meetingAt).toISOString(), meetingSourceType: values.meetingSourceType,
        };
        if (values.file) await uploadMeetingNote(meetingFields, values.file);
        else await createMeetingNote({ ...meetingFields, text: values.text.trim() });
        setToast('Meeting note saved. Knowledge extraction is now handled by the backend workflow.');
      }
      const meetingListChanged = ['meeting', 'meetingVersion'].includes(createMode);
      const reopenMeetingId = createMode === 'meetingVersion' ? read(editingRecord?.source || editingRecord?.Source || editingRecord, 'id', 'Id') : '';
      setCreateMode(''); setEditingRecord(null); setCreateOpen(false);
      await reloadWorkspace();
      if (meetingListChanged) await loadAllMeetingNotes();
      if (reopenMeetingId) {
        try { setMeetingDetail(await getKnowledgeSource(reopenMeetingId)); }
        catch (error) { setToast(error?.data?.detail || error?.message || 'The new version was saved, but the latest details could not be loaded.'); }
      }
    } finally { setCreating(false); }
  };

  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const status = params.get('status');
    const pendingId = params.get('pendingId');
    if (status === 'success') {
      setToast('Jira authorization completed. Refreshing the company connection status…');
      reloadWorkspace();
      window.history.replaceState({}, '', window.location.pathname);
    } else if (status === 'select-site' && pendingId) {
      setJiraPending({ pendingId, sites: [], selectedCloudId: '', loading: true, error: '' });
      getPendingJiraSites(pendingId).then((sites) => {
        const list = Array.isArray(sites) ? sites : [];
        setJiraPending((current) => current ? { ...current, sites: list, selectedCloudId: list[0]?.cloudId || list[0]?.CloudId || '', loading: false } : current);
      }).catch((error) => setJiraPending((current) => current ? { ...current, loading: false, error: error?.data?.detail || error?.data?.message || error.message } : current));
      window.history.replaceState({}, '', window.location.pathname);
    } else if (status === 'confirm' && params.get('completionId')) {
      const completionId = params.get('completionId');
      setGithubPending({ completionId, kind: '', githubLogin: '', installations: [], selectedInstallationId: '', loading: true, submitting: false, error: '' });
      getGitHubPending(completionId).then(async (pending) => {
        const installations = Array.isArray(pending?.installations) ? pending.installations : [];
        const kind = String(pending?.kind || pending?.purpose || '').toLowerCase();
        setGithubPending((current) => current ? { ...current, kind, githubLogin: pending?.login || pending?.githubLogin || '', installations, selectedInstallationId: installations.length === 1 ? String(installations[0].installationId) : '', loading: false } : current);
      }).catch((error) => setGithubPending((current) => current ? { ...current, loading: false, error: error?.data?.message || error?.message || 'GitHub confirmation could not be loaded.' } : current));
      window.history.replaceState({}, '', window.location.pathname);
    } else if (status === 'cancelled') {
      setToast('OAuth authorization was cancelled. No connection was changed.');
      window.history.replaceState({}, '', window.location.pathname);
    } else if (status === 'awaiting-approval') {
      setToast('GitHub installation is waiting for an organization owner approval.');
      window.history.replaceState({}, '', window.location.pathname);
    } else if (status === 'no-eligible-installations') {
      setToast('No eligible GitHub App installation was found for this account. Install the SynTrace GitHub App and try again.');
      window.history.replaceState({}, '', window.location.pathname);
    }
  }, []);

  const finishJiraSiteSelection = async () => {
    if (!jiraPending?.pendingId || !jiraPending.selectedCloudId) return;
    setJiraPending((current) => ({ ...current, submitting: true, error: '' }));
    try {
      await completeJiraConnection(jiraPending.pendingId, jiraPending.selectedCloudId);
      setJiraPending(null); setToast('Jira site connected successfully.'); await reloadWorkspace();
    } catch (error) { setJiraPending((current) => current ? { ...current, submitting: false, error: error?.data?.detail || error?.data?.message || error.message } : current); }
  };

  const loadKnowledgeWithFilters = async (filters) => {
    setKnowledgeFilters(filters);
    try { const params = { skip: 0, take: 100, ...Object.fromEntries(Object.entries(filters).filter(([key, value]) => key !== 'meetingToDate' && key !== 'meetingFromDate' && value)) }; const result = await getKnowledgeSources(params); const payload = result?.data ?? result?.result ?? result; const rows = Array.isArray(payload) ? payload : payload?.items || payload?.sources || payload?.knowledgeSources || []; setKnowledgePageSources(rows); }
    catch (error) { setToast(error?.data?.detail || error?.data?.message || error?.message || 'Knowledge sources could not be filtered.'); }
  };

  // Never turn unavailable/forbidden metrics into synthetic counts.
  const metricMeta = {projects:['folder','blue','projects'], employees:['users','mint','team'], clients:['users','navy','clients'], tasks:['check','blue','tasks'], myTasks:['check','teal','tasks'], sprints:['calendar','mint','tasks'], gitHub:['link','navy','integrations'], Commits:['graph','teal','integrations'], PullRequests:['graph','blue','integrations']};
  const serverMetrics = can(PK.Dashboard.Read) && dashboardStats.status === 'ready' ? (dashboardStats.data?.metrics || []).map(metric => {
    const [icon,tone,view] = metricMeta[metric.id] || ['database','blue',null];
    return {...metric, icon, tone, view};
  }) : [];

  const jiraConnectionLabel = jiraStatus.connected === true ? 'Connected' : jiraStatus.connected === false ? 'Not connected' : (jiraStatus.error?.includes('restricted') ? 'Restricted' : 'Unavailable');
  const jiraSite = jiraStatus.site || jiraStatus.siteUrl || jiraStatus.jiraSiteUrl;
  const jiraLastSync = jiraStatus.lastSyncedAt ? `Last sync ${formatDate(jiraStatus.lastSyncedAt)}` : 'No successful sync timestamp returned';
  const githubConnectionLabel = githubStatus.suspended ? 'Suspended' : githubStatus.connected === true ? 'Connected' : githubStatus.connected === false ? 'Not connected' : (githubStatus.error?.includes('restricted') ? 'Restricted' : 'Unavailable');

  return (
    <main className="st-stage st-executive-shell">
      <div className="st-frame">
        {toast && <div className="st-toast" role="status"><Icon name="info" size={15}/><span>{toast}</span><button type="button" aria-label="Dismiss notification" onClick={() => setToast('')}><Icon name="close" size={14}/></button></div>}
        {managedEmployee && <EmployeeManageDialog key={String(managedEmployee.id ?? managedEmployee.Id)} employee={managedEmployee} canUpdate={can(PK.Employees.Update)} canAssignRoles={can(PK.Employees.AssignRoles)} canDelete={can(PK.Employees.Delete)} companyRoles={companyRoles} currentEmployeeId={String(employees.find((item) => String(item.email ?? item.Email ?? '').toLowerCase() === String(user?.email || '').toLowerCase())?.id ?? '')} onClose={() => setManagedEmployee(null)} onChanged={async (message) => { setToast(message); await reloadWorkspace(); }}/>}
        {managedProject && <ProjectManageDialog key={projectIdOf(managedProject)} project={managedProject} employees={employees} canManageMembers={can(PK.Projects.ManageMembers)} canMapJira={can(PK.Jira.ManageProjectMapping)} canReadGitHub={can(PK.GitHub.ReadActivity)} canReadJira={can(PK.Jira.Read)} onClose={() => setManagedProject(null)} onChanged={async (message) => { setToast(message); await reloadWorkspace(); }}/>}
        {createMode && <WorkspaceCreateDialog key={`${createMode}-${editingRecord ? (editingRecord.clientId || editingRecord.ClientId || editingRecord.projectId || editingRecord.ProjectId || '') : 'new'}`} mode={createMode} initialRecord={editingRecord} clients={clients} projects={projects} roles={companyRoles} employees={employees} canSetupTeam={can(PK.Projects.ManageMembers)} canSetupJira={can(PK.Jira.ManageProjectMapping)} canSetupGitHub={can(PK.GitHub.ManageBindings)} busy={creating} onClose={() => { if (!creating) { setCreateMode(''); setEditingRecord(null); } }} onSubmit={handleCreateResource}/>}
        {profileEditOpen && (
          <div className="st-dialog-backdrop" role="presentation">
            <section className="st-dialog" role="dialog" aria-modal="true" aria-labelledby="st-profile-edit-title">
              <header className="st-dialog__header">
                <div>
                  <span className="st-section-label">YOUR ACCOUNT</span>
                  <h2 id="st-profile-edit-title">Edit profile</h2>
                  <p>Update the profile details stored for your employee account.</p>
                </div>
                <button type="button" className="st-dialog__close" onClick={() => setProfileEditOpen(false)} aria-label="Close">×</button>
              </header>
              <form className="st-dialog__form" onSubmit={saveProfile}>
                <label>
                  First name
                  <input autoComplete="given-name" maxLength={100} required value={profileDraft.firstName}
                    onChange={(event) => setProfileDraft((current) => ({ ...current, firstName: event.target.value }))}/>
                </label>
                <label>
                  Last name
                  <input autoComplete="family-name" maxLength={100} required value={profileDraft.lastName}
                    onChange={(event) => setProfileDraft((current) => ({ ...current, lastName: event.target.value }))}/>
                </label>
                <label>
                  Phone number <span>Optional</span>
                  <input type="tel" autoComplete="tel" maxLength={40} value={profileDraft.phoneNumber}
                    onChange={(event) => setProfileDraft((current) => ({ ...current, phoneNumber: event.target.value }))}/>
                </label>
                <label>
                  Email
                  <input type="email" value={user?.email || ''} readOnly disabled/>
                </label>
                {profileError && <div className="st-dialog__error" role="alert">{profileError}</div>}
                <footer className="st-dialog__footer">
                  <button type="button" className="st-dialog__cancel" disabled={profileSaving} onClick={() => setProfileEditOpen(false)}>Cancel</button>
                  <button type="submit" className="st-dialog__submit" disabled={profileSaving}>{profileSaving ? 'Saving…' : 'Save profile'}</button>
                </footer>
              </form>
            </section>
          </div>
        )}
        {jiraPending && <div className="st-dialog-backdrop" role="presentation"><section className="st-dialog st-jira-site-dialog" role="dialog" aria-modal="true" aria-labelledby="st-jira-site-title"><header className="st-dialog__header"><div><span className="st-section-label">ATLASSIAN AUTHORIZATION</span><h2 id="st-jira-site-title">Choose your Jira site</h2><p>Select the company Jira Cloud site to finish linking this workspace.</p></div><button type="button" className="st-dialog__close" onClick={() => setJiraPending(null)} aria-label="Close">×</button></header><div className="st-dialog__form">{jiraPending.loading ? <div className="st-chat-loading">Loading available Jira sites…</div> : jiraPending.sites.length ? <label>Jira Cloud site<select value={jiraPending.selectedCloudId} onChange={(event) => setJiraPending((current) => ({ ...current, selectedCloudId: event.target.value }))}>{jiraPending.sites.map((site) => <option key={site.cloudId || site.CloudId} value={site.cloudId || site.CloudId}>{site.siteUrl || site.SiteUrl}</option>)}</select></label> : <p className="st-dialog__hint">No Jira sites were returned for this authorization.</p>}{jiraPending.error && <div className="st-dialog__error" role="alert">{jiraPending.error}</div>}<footer className="st-dialog__footer"><button type="button" className="st-dialog__cancel" onClick={() => setJiraPending(null)}>Cancel</button><button type="button" className="st-dialog__submit" disabled={jiraPending.loading || jiraPending.submitting || !jiraPending.selectedCloudId} onClick={finishJiraSiteSelection}>{jiraPending.submitting ? 'Connecting…' : 'Connect site'}</button></footer></div></section></div>}
        {githubPending && <div className="st-dialog-backdrop" role="presentation"><section className="st-dialog" role="dialog" aria-modal="true" aria-labelledby="st-github-confirm-title"><header className="st-dialog__header"><div><span className="st-section-label">GITHUB AUTHORIZATION</span><h2 id="st-github-confirm-title">{githubPending.kind === 'employee' ? 'Confirm personal GitHub account' : 'Choose GitHub installation'}</h2><p>{githubPending.kind === 'employee' ? 'Link this GitHub identity to your SynTrace employee account' : 'Confirm the organization installation SynTrace may access'}{githubPending.githubLogin ? ` · @${githubPending.githubLogin}` : ''}.</p></div><button type="button" className="st-dialog__close" onClick={() => setGithubPending(null)} aria-label="Close">×</button></header><div className="st-dialog__form">{githubPending.loading ? <div className="st-chat-loading">Loading GitHub authorization…</div> : githubPending.kind === 'employee' ? <p className="st-dialog__hint">Only your personal GitHub identity will be linked. No organization installation or repository access is being selected here.</p> : githubPending.installations.length ? <label>GitHub installation<select value={githubPending.selectedInstallationId} onChange={(event) => setGithubPending((current) => ({ ...current, selectedInstallationId: event.target.value }))}><option value="">Choose an installation</option>{githubPending.installations.map((item) => <option key={item.installationId} value={item.installationId}>{item.accountLogin} · {item.accountType}{item.repositoryCount != null ? ` · ${item.repositoryCount} repositories` : ''}</option>)}</select></label> : <p className="st-dialog__hint">No eligible installation was returned. Install the SynTrace GitHub App for the organization, then restart the connection.</p>}{githubPending.error && <div className="st-dialog__error" role="alert">{githubPending.error}</div>}<footer className="st-dialog__footer"><button type="button" className="st-dialog__cancel" onClick={() => setGithubPending(null)}>Cancel</button><button type="button" className="st-dialog__submit" disabled={githubPending.loading || githubPending.submitting || (githubPending.kind !== 'employee' && !githubPending.selectedInstallationId)} onClick={handleGitHubComplete}>{githubPending.submitting ? 'Connecting…' : githubPending.kind === 'employee' ? 'Confirm personal account' : 'Confirm installation'}</button></footer></div></section></div>}
        {githubMapOpen && <div className="st-dialog-backdrop" role="presentation"><section className="st-dialog" role="dialog" aria-modal="true" aria-labelledby="st-github-map-title"><header className="st-dialog__header"><div><span className="st-section-label">PROJECT REPOSITORY</span><h2 id="st-github-map-title">Map a GitHub repository</h2><p>Connect one repository to a project. SynTrace will index commits, pull requests and permitted code context.</p></div><button type="button" className="st-dialog__close" onClick={() => setGithubMapOpen(false)} aria-label="Close">×</button></header><div className="st-dialog__form">{!projects.length ? <p className="st-dialog__hint">Create a project before mapping a repository.</p> : <><label>Project<select value={githubProjectId} onChange={(event) => handleGitHubProjectChange(event.target.value)}>{projects.map((project) => { const id = projectIdOf(project); return <option key={id} value={id}>{projectLabel(project)}</option>; })}</select></label><label>GitHub repository<select value={githubRepositoryId} onChange={(event) => setGithubRepositoryId(event.target.value)} disabled={githubLoading || !githubRepositories.length}><option value="">Choose a repository</option>{githubRepositories.map((repo) => <option key={repo.repositoryId} value={repo.repositoryId}>{repo.fullName}{repo.isPrivate ? ' · Private' : ''}</option>)}</select></label>{githubLoading && <div className="st-chat-loading">Loading repository access…</div>}{githubProjectStatus?.fullName && <p className="st-dialog__hint">Current mapping: {githubProjectStatus.fullName} · Sync: {statusText(githubProjectStatus.syncStatus)} · Access: {statusText(githubProjectStatus.accessStatus || githubProjectStatus.repositoryStatus || (String(githubProjectStatus.syncStatus || '').toLowerCase() === 'unavailable' ? 'Unavailable' : 'Backend verified'))} · Cleanup: {statusText(githubProjectStatus.cleanupStatus || 'Not required')}. Cached activity is not considered valid after access revocation or while cleanup is pending.</p>}{!githubLoading && !githubRepositories.length && <p className="st-dialog__hint">No repositories were returned. Check the GitHub App installation and repository permissions.</p>}</> }<footer className="st-dialog__footer"><button type="button" className="st-dialog__cancel" onClick={() => setGithubMapOpen(false)}>Close</button>{githubProjectStatus?.repositoryId && <button type="button" className="st-dialog__cancel" disabled={githubBusy || githubLoading} onClick={handleGitHubUnmap}>Unlink</button>}{githubProjectStatus?.repositoryId && <button type="button" className="st-dialog__cancel" disabled={githubBusy || githubLoading || ['pending','running','inprogress'].includes(String(githubProjectStatus.cleanupStatus || '').toLowerCase()) || ['unavailable','revoked','suspended'].includes(String(githubProjectStatus.accessStatus || githubProjectStatus.repositoryStatus || githubProjectStatus.syncStatus || '').toLowerCase())} onClick={handleGitHubSync}>Sync now</button>}<button type="button" className="st-dialog__submit" disabled={githubBusy || githubLoading || !githubProjectId || !githubRepositoryId || !projects.length || (githubProjectStatus?.repositoryId && String(githubProjectStatus.repositoryId) !== githubRepositoryId)} onClick={handleGitHubMap}>{githubBusy ? 'Working…' : githubProjectStatus?.repositoryId ? 'Repository mapped' : 'Map repository'}</button></footer></div></section></div>}
        {meetingDetail && <KnowledgeSourceDetailDialog meetingDetail={meetingDetail} meetingDetailLoading={meetingDetailLoading} meetingDetailError={meetingDetailError} canReviewMeetingNotes={canReviewMeetingNotes} meetingEvidenceDecisions={meetingEvidenceDecisions} setMeetingEvidenceDecisions={setMeetingEvidenceDecisions} meetingReviewing={meetingReviewing} meetingRetrying={meetingRetrying} meetingDeleting={meetingDeleting} onClose={() => setMeetingDetail(null)} onRefresh={handleRefreshMeetingNote} onNewVersion={startMeetingVersion} onDelete={handleDeleteMeetingNote} onReview={handleReviewMeetingNote} onRetry={handleRetryMeetingNote} projects={projects} clients={clients} onLinkProject={handleLinkMeetingProject}/>}
        <header className="st-topbar">
          <div className="st-topbar__brand-area">
            <button
              type="button"
              className="st-sidebar-visibility-toggle"
              onClick={() => setSidebarVisible((visible) => !visible)}
              aria-label={sidebarVisible ? 'Hide navigation sidebar' : 'Show navigation sidebar'}
              aria-expanded={sidebarVisible}
              aria-controls="st-workspace-navigation"
              title={sidebarVisible ? 'Hide navigation sidebar' : 'Show navigation sidebar'}
            >
              <Icon name="panel" size={19}/>
            </button>
            <a className="st-brand" href="#workspace" onClick={(event) => { event.preventDefault(); openNav({ id: 'overview' }); workspaceScrollRef.current?.scrollTo({ top: 0, behavior: 'smooth' }); }} aria-label="SynTrace home"><img src={assetUrl('assets/syntrace-mark.webp')} alt="SynTrace"/></a>
            <div className="st-workspace-switcher"><span className="st-workspace-symbol">S</span><span><strong>SynTrace</strong><small>{loading ? 'Loading workspace…' : 'Company workspace'}</small></span></div>
          </div>
          <label className="st-search"><Icon name="search" size={17}/><input ref={searchRef} value={query} onChange={(event) => setQuery(event.target.value)} onFocus={() => { const target = ['knowledge', 'clients', 'team', 'meeting-notes'].includes(activeView) ? activeView : 'projects'; if (activeView !== target) openNav({ id: target }); }} placeholder={activeView === 'knowledge' ? 'Search knowledge…' : activeView === 'clients' ? 'Search clients…' : activeView === 'team' ? 'Search team…' : activeView === 'meeting-notes' ? 'Search meeting notes…' : 'Search projects…'} aria-label={activeView === 'knowledge' ? 'Search knowledge sources' : activeView === 'clients' ? 'Search clients' : activeView === 'team' ? 'Search team members' : activeView === 'meeting-notes' ? 'Search meeting notes' : 'Search accessible projects'}/><kbd>⌘ K</kbd></label>
          <div className="st-topbar__tools">
            {can(PK.Notifications.Read) && <NotificationBell onOpenInbox={() => openNav({ id: 'notifications' })} onToast={setToast}/>}
            <ThemeToggle className="st-theme-toggle"/>
            <div className="st-dropdown-anchor"><button type="button" className="st-profile-button" onClick={() => setProfileOpen((open) => !open)} aria-label="Open profile menu" aria-expanded={profileOpen}>{profileAvatar ? <img src={profileAvatar} alt=""/> : <span>{initials}</span>}</button>
              {profileMounted && <div className={`st-popover st-profile-popover ${profileClosing ? 'is-closing' : ''}`} aria-hidden={profileClosing} inert={profileClosing}><strong>{displayName}</strong><small>{user?.email}</small><span className="st-profile-role">{roleNames.join(', ') || 'Workspace member'}</span><button type="button" onClick={() => openNav({ id: 'profile' })}><Icon name="users" size={15}/> My profile</button><button type="button" onClick={() => openNav({ id: 'settings' })}><Icon name="settings" size={15}/> Settings & preferences</button><button type="button" onClick={openProfileEditor}><Icon name="edit" size={15}/> Edit personal details</button><button type="button" onClick={handleSignOut}><Icon name="logout" size={15}/>Sign out</button></div>}
            </div>
          </div>
        </header>

        <div className={`st-frame__body ${sidebarVisible ? '' : 'is-sidebar-hidden'}`}>
          <aside id="st-workspace-navigation" className="st-rail" aria-label="Workspace navigation" aria-hidden={!sidebarVisible} inert={!sidebarVisible}>
            <div className="st-rail__primary">
              {['WORKSPACE', 'AI TOOLS', 'MANAGE'].map((group) => <div className="st-rail__group" key={group}>
                <span className="st-rail__group-label">{group}</span>
                {navItems.filter((item) => item.group === group).map((item) => <button key={item.id} type="button" title={item.label} aria-label={item.label} aria-current={activeNav === item.id ? 'page' : undefined} className={`st-rail__item ${activeNav === item.id ? 'is-active' : ''}`} onClick={() => openNav(item)}><Icon name={item.icon} size={18}/><span>{item.label}</span><Icon name="arrow" size={13} className="st-rail__item-arrow"/></button>)}
              </div>)}
            </div>
            <div className="st-rail__bottom">
              <div className="st-rail__group st-rail__account-group">
                <span className="st-rail__group-label">ACCOUNT</span>
                {navItems.filter((item) => item.group === 'ACCOUNT').map((item) => <button key={item.id} type="button" title={item.label} aria-label={item.label} aria-current={activeNav === item.id ? 'page' : undefined} className={`st-rail__item ${activeNav === item.id ? 'is-active' : ''}`} onClick={() => openNav(item)}><Icon name={item.icon} size={18}/><span>{item.label}</span><Icon name="arrow" size={13} className="st-rail__item-arrow"/></button>)}
              </div>
              <button type="button" className="st-rail__item st-rail__refresh" title="Reload workspace data" aria-label="Reload workspace data" onClick={reloadWorkspace}><Icon name="refresh" size={18}/><span>Refresh data</span></button>
            </div>
          </aside>

          <section className="st-workspace" aria-label="SynTrace workspace">
            <div className="st-workspace__scroll" ref={workspaceScrollRef} key={activeView}>
              {permissions.loading && !['profile', 'settings'].includes(activeView) ? <LoadingState label="Verifying effective permissions…"/> : permissions.failed && !['profile', 'settings'].includes(activeView) ? <ForbiddenState title="Permissions could not be verified" message="Private workspace data stays hidden until the backend permissions endpoint is available." onRetry={permissions.refresh}/> : !viewAllowed[activeView] ? <ForbiddenState title="Access restricted" message="Your current backend permissions do not allow this workspace view."/> : activeView === 'notifications' ? <NotificationCenterPage onToast={setToast}/> : activeView === 'tasks' ? <TasksPage projects={projects} canReadProject={can(PK.Tasks.Read)} canReadOwn={can(PK.Tasks.ReadOwn)} canReadJira={can(PK.Jira.Read)}/> : activeView === 'traceability' ? <TraceabilityPage projects={projects} permissions={{ canEdit: can(PK.Requirements.Edit) && can(PK.Requirements.Approve), canDecide: can(PK.Requirements.Edit) && can(PK.Requirements.Approve), canReadJira: can(PK.Jira.Read) && can(PK.Tasks.Read), canReadGitHub: can(PK.GitHub.ReadActivity) && can(PK.GitHub.ReadCode) }}/> : activeView === 'jira-write' ? <JiraWritePage projects={projects} permissions={{ canCreateIssues: can(PK.Jira.CreateIssues), canEditIssues: can(PK.Jira.EditIssues), canAssignIssues: can(PK.Jira.AssignIssues), canAddComments: can(PK.Jira.AddComments), canTransitionIssues: can(PK.Jira.TransitionIssues), canDeleteIssues: can(PK.Jira.DeleteIssues), canBulkOperations: can(PK.Jira.BulkOperations) }} canReauthorize={can(PK.Jira.ConnectPersonal) || can(PK.Jira.ManageCompanyConnection)}/> : activeView === 'profile' ? <ProfilePage user={user} roleNames={roleNames} avatar={profileAvatar} onPhotoChange={handleProfilePhotoChange} onPhotoRemove={handleProfilePhotoRemove} onEditProfile={openProfileEditor} onOpenSettings={() => openNav({ id: 'settings' })}/> : activeView === 'settings' ? <SettingsPage user={user} roleNames={roleNames} avatar={profileAvatar} onOpenProfile={() => openNav({ id: 'profile' })} onSignOut={handleSignOut}/> : activeView === 'assistant' ? <ChatPage currentUser={user} userAvatar={profileAvatar} companionState={jarvisState} companion={<JarvisCompanion state={jarvisState} expanded onToggle={() => { const previous = allNavItems.find(item => item.id === jarvisReturnView.current && item.visible) || allNavItems.find(item => item.id !== 'assistant' && item.visible); if (previous) openNav(previous); }}/>} onCompanionState={setJarvisState}/> : activeView === 'meeting-notes' ? (
                <MeetingNotesPage sources={meetingNoteSources} projects={projects} clients={clients} loading={meetingNotesLoading} error={meetingNotesError} query={query} canCreate={meetingCaps.canCreate} onCreate={() => { setEditingRecord(null); setCreateMode('meeting'); }} onRefresh={loadAllMeetingNotes} onOpenSource={handleOpenMeetingNote}/>
              ) : activeView === 'clients' ? (
                <ClientsPage clients={clients} projects={projects} loading={loading} error={resourceErrors.clients} query={query} canCreate={can(PK.Clients.Create)} canUpdate={can(PK.Clients.Update)} onCreate={() => { setEditingRecord(null); setCreateMode('client'); }} onEdit={(client) => { setEditingRecord(client); setCreateMode('clientEdit'); }} onRefresh={reloadWorkspace}/>
              ) : activeView === 'roles' ? <RolesPermissionsPage canManage={can(PK.Roles.ManagePermissions)} canCreate={can(PK.Roles.Create)} canUpdate={can(PK.Roles.Update)} canDelete={can(PK.Roles.Delete)} onChanged={() => permissions.refresh()} onRolesChanged={setCompanyRoles} onAddEmployee={can(PK.Employees.Create) && can(PK.Employees.AssignRoles) ? async () => { try { const roles = await getCompanyRoles(); setCompanyRoles(roles); if (!roles.length) { setToast('Create a role first, then add an employee with it.'); return; } setEditingRecord(null); setCreateMode('employee'); } catch (error) { setToast(error?.data?.detail || error?.data?.message || error?.message || 'Roles could not be loaded.'); } } : undefined}/>
              : activeView === 'audit' ? <AuditPage employees={employees} roles={companyRoles}/>
              : activeView === 'meetings' ? <MeetingAI projects={projects} onBack={() => openNav({ id: 'overview' })}/> : activeView === 'live-meetings' ? <MeetingsCenter projects={projects}/> : activeView === 'integrations' ? (
                <IntegrationHub
                  githubStatus={githubStatus}
                  jiraStatus={jiraStatus}
                  githubBusy={githubBusy}
                  jiraBusy={jiraSyncing}
                  orgControls={orgIntegrationControls}
                  showOrganization={showOrgIntegrations}
                  canConnectGitHub={can(PK.GitHub.ConnectPersonal)}
                  canConnectJira={can(PK.Jira.ConnectPersonal)}
                  meetingCount={meetingNotes.length}
                  onConnectGitHub={handleGitHubConnect}
                  onAuthorizeCompanyGitHub={handleGitHubAuthorizeExisting}
                  onManageGitHub={openGitHubMapping}
                  onConnectJira={handleJiraConnect}
                  onSyncJira={handleJiraSync}
                  onCreateMeeting={() => openNav({ id: 'meetings' })}
                  onViewMeetings={() => openNav({ id: 'meetings' })}
                  onSlackConnect={() => setToast('Slack connection requires backend OAuth, secure token storage, callback and event/webhook endpoints. No Slack integration API is currently available.')}
                  personalIdentities={personalIdentities}
                  personalBusy={personalBusy}
                  onConnectPersonal={handlePersonalConnect}
                  onDisconnectPersonal={handlePersonalDisconnect}
                />
              ) : activeView === 'graph' ? (
                <KnowledgeGraphGatewayPage searchRef={graphSearchRef} initialQuery={graphQuery}/>
              ) : activeView === 'team' ? (
                <TeamPage employees={employees} loading={loading} error={resourceErrors.employees} query={query} canCreate={can(PK.Employees.Create) && can(PK.Employees.AssignRoles)} canManage={canManageEmployees} onManageEmployee={async (employee) => { try { if (!companyRoles.length) setCompanyRoles(await getCompanyRoles()); setManagedEmployee(employee); } catch (error) { setToast(error?.data?.detail || error?.data?.message || error?.message || 'Could not load company roles.'); } }} onAddEmployee={can(PK.Employees.Create) && can(PK.Employees.AssignRoles) ? async () => { try { const roles = await getCompanyRoles(); setCompanyRoles(roles); if (!roles.length) { setToast('No company roles were returned. Check Admin access and create a role before adding an employee.'); return; } setEditingRecord(null); setCreateMode('employee'); } catch (error) { setToast(error?.data?.detail || error?.data?.message || error?.message || 'Could not load company roles.'); } } : undefined}/>
              ) : activeView === 'projects' ? (
                <ProjectsPage projects={projects} clients={clients} sourceCounts={projectSourceCounts} loading={loading} query={query} canCreateProject={can(PK.Projects.Create)} canCreateClient={can(PK.Clients.Create)} canUpdateProject={can(PK.Projects.Update)} onCreate={() => { setEditingRecord(null); setCreateMode('project'); }} onCreateClient={() => { setEditingRecord(null); setCreateMode('client'); }} onEditProject={(project) => { setEditingRecord(project); setCreateMode('projectEdit'); }} onManageProject={(project) => setManagedProject(project)} onRefresh={reloadWorkspace} onOpenProject={viewAllowed.graph ? (project) => { setGraphQuery(projectLabel(project)); openNav({ id: 'graph' }); } : undefined}/>
              ) : activeView === 'knowledge' ? (
                <KnowledgePage sources={knowledgePageSources} projects={projects} clients={clients} loading={loading} query={query} filters={knowledgeFilters} onFiltersChange={loadKnowledgeWithFilters} knowledgeAvailable={resourceStates.knowledge === 'Available'} onOpenSource={handleOpenMeetingNote} onOpenGraph={() => openNav({ id: 'graph' })} onStartMeeting={() => openNav({ id: 'meetings' })}/>
              ) : (
                <>
                  <DashboardPage
                    displayName={displayName}
                    projects={projects}
                    knowledgeSources={knowledgeSources}
                    integrations={{ jira: resourceStates.jira === 'Available' ? jiraConnectionLabel : resourceStates.jira, github: resourceStates.github === 'Available' ? githubConnectionLabel : resourceStates.github }}
                    onOpenSource={handleOpenMeetingNote}
                    loading={loading}
                    failures={snapshot.failures}
                    onNavigate={(id) => openNav({ id })}
                    onRefresh={() => { reloadWorkspace(); dashboardStats.reload(); }}
                    metrics={serverMetrics}
                    statistics={can(PK.Dashboard.Read) && dashboardStats.status === 'ready' ? dashboardStats.data : null}
                    statisticsStatus={dashboardStats.status}
                    allowedViews={allNavItems.filter(item => item.visible).map(item => item.id)}
                    meetingDataAvailable={resourceStates.knowledge === 'Available'}
                    projectDataAvailable={resourceStates.projects === 'Available'}
                  />
                  {can(PK.Onboarding.Manage) && <OnboardingPanel
                    onNavigate={(id) => openNav({ id })}
                    permissions={{
                      canCreateEmployee: can(PK.Employees.Create),
                      canCreateProject: can(PK.Projects.Create),
                      canManageJira: can(PK.Jira.ManageCompanyConnection) || can(PK.Jira.ConnectPersonal),
                      canManageGitHub: can(PK.GitHub.ManageCompanyConnection) || can(PK.GitHub.ConnectPersonal),
                    }}
                  />}
                </>
              )}
            </div>
          </section>
        </div>
      </div>
      {!permissions.loading && !permissions.failed && viewAllowed.assistant && !profileEditOpen && !createMode && !managedEmployee && !managedProject && !jiraPending && !githubPending && !meetingDetail && !['assistant', 'meetings', 'live-meetings'].includes(activeView) && <JarvisCompanion key={profileAvatarKey} state="idle" expanded={false} onToggle={() => { jarvisReturnView.current = activeView; setJarvisState('idle'); openNav({ id: 'assistant' }); }}/>}
    </main>
  );
}
