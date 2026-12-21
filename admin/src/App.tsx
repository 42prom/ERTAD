import React, { lazy, Suspense, useEffect, useState } from 'react';
import { BrowserRouter, Routes, Route, Navigate } from 'react-router-dom';
import Login from './pages/Login';
import { ADMIN_AUTH_EXPIRED_EVENT, authApi } from './api/client';

const Layout = lazy(() => import('./components/Layout'));
const Workspace = lazy(() => import('./pages/Workspace'));
const Members = lazy(() => import('./pages/Members'));
const Positions = lazy(() => import('./pages/Positions'));
const Platform = lazy(() => import('./pages/Platform'));
const Feed = lazy(() => import('./pages/Feed'));
const Channels = lazy(() => import('./pages/Channels'));
const AccountSecurity = lazy(() => import('./pages/AccountSecurity'));
const Invitations = lazy(() => import('./pages/Invitations'));
const VerifyEmail = lazy(() => import('./pages/VerifyEmail'));
const ConfirmEmailChange = lazy(() => import('./pages/ConfirmEmailChange'));
const ActivateAccount = lazy(() => import('./pages/ActivateAccount'));
const RecoverAccount = lazy(() => import('./pages/RecoverAccount'));
const PrivacyPolicy = lazy(() => import('./pages/PrivacyPolicy'));
const AccountDeletion = lazy(() => import('./pages/AccountDeletion'));
const Reviews = lazy(() => import('./pages/Reviews'));
const Units = lazy(() => import('./pages/Units'));
const Tasks = lazy(() => import('./pages/Tasks'));
const Events = lazy(() => import('./pages/Events'));
const Collective = lazy(() => import('./pages/Collective'));
const InboxPage = lazy(() => import('./pages/Inbox'));
const Contribution = lazy(() => import('./pages/Contribution'));
const Decisions = lazy(() => import('./pages/Decisions'));

type AuthStatus = 'checking' | 'authenticated' | 'guest';

class ErrorBoundary extends React.Component<
  { children: React.ReactNode },
  { hasError: boolean }
> {
  state = { hasError: false };

  static getDerivedStateFromError() {
    return { hasError: true };
  }

  render() {
    if (this.state.hasError) {
      return (
        <div
          role="alert"
          className="min-h-screen bg-[var(--background)] text-[var(--text)] flex items-center justify-center p-6"
        >
          <div className="max-w-md w-full rounded-xl border border-[var(--border)] bg-[var(--surface)] p-6 space-y-4 text-center">
            <h1 className="text-lg font-semibold">
              გვერდის ჩატვირთვის შეცდომა / Unexpected interface error
            </h1>
            <p className="text-sm text-[var(--muted)]">
              სცადეთ გვერდის განახლება. / Please reload the console.
            </p>
            <button
              type="button"
              onClick={() => window.location.reload()}
              className="rounded-lg bg-primary-600 px-4 py-2 text-sm font-medium text-white hover:bg-primary-700"
            >
              განახლება / Reload
            </button>
          </div>
        </div>
      );
    }
    return this.props.children;
  }
}

function RequireAdmin({ children, status }: { children: React.ReactNode; status: AuthStatus }) {
  if (status === 'checking') {
    return (
      <div
        role="status"
        className="min-h-screen bg-[var(--background)] text-[var(--text)] flex items-center justify-center"
      >
        მიმდინარეობს უსაფრთხო სესიის შემოწმება… / Checking secure session…
      </div>
    );
  }
  if (status !== 'authenticated') {
    return <Navigate to="/login" replace />;
  }
  return <>{children}</>;
}

const GUEST_PUBLIC_ROUTES = new Set([
  '/activate',
  '/recover',
  '/verify-email',
  '/verify-email-change',
  '/privacy',
  '/account-deletion',
]);

let inFlightMePromise: Promise<void> | null = null;

function App() {
  const isGuestPublicRoute = GUEST_PUBLIC_ROUTES.has(window.location.pathname);
  const [authStatus, setAuthStatus] = useState<AuthStatus>(
    isGuestPublicRoute ? 'guest' : 'checking',
  );

  useEffect(() => {
    if (GUEST_PUBLIC_ROUTES.has(window.location.pathname)) {
      return;
    }
    let live = true;
    if (!inFlightMePromise) {
      inFlightMePromise = authApi
        .me()
        .then((response) => {
          sessionStorage.setItem('admin_csrf', response.csrfToken);
          sessionStorage.setItem('admin_user', JSON.stringify(response.user));
          if (live) setAuthStatus('authenticated');
        })
        .catch(() => {
          if (live) setAuthStatus('guest');
        })
        .finally(() => {
          inFlightMePromise = null;
        });
    } else {
      void inFlightMePromise.then(() => {
        if (!live) return;
        const user = sessionStorage.getItem('admin_user');
        setAuthStatus(user ? 'authenticated' : 'guest');
      });
    }
    return () => {
      live = false;
    };
  }, []);

  useEffect(() => {
    const onExpired = () => setAuthStatus('guest');
    window.addEventListener(ADMIN_AUTH_EXPIRED_EVENT, onExpired);
    return () => window.removeEventListener(ADMIN_AUTH_EXPIRED_EVENT, onExpired);
  }, []);

  return (
    <BrowserRouter>
      <ErrorBoundary>
        <Suspense
          fallback={
            <div
              role="status"
              className="min-h-screen bg-[var(--background)] text-[var(--text)] flex items-center justify-center"
            >
              იტვირთება უსაფრთხო კონსოლი… / Loading secure console…
            </div>
          }
        >
          <Routes>
            {/* Login route */}
            <Route path="/login" element={<Login onLogin={() => setAuthStatus('authenticated')} />} />
            <Route path="/activate" element={<ActivateAccount />} />
            <Route path="/recover" element={<RecoverAccount />} />
            <Route path="/verify-email" element={<VerifyEmail />} />
            <Route path="/verify-email-change" element={<ConfirmEmailChange />} />
            <Route path="/privacy" element={<PrivacyPolicy />} />
            <Route path="/account-deletion" element={<AccountDeletion />} />

            {/* Protected admin routes */}
            <Route
              path="/"
              element={
                <RequireAdmin status={authStatus}>
                  <Layout onLogout={() => setAuthStatus('guest')} />
                </RequireAdmin>
              }
            >
              <Route index element={<Navigate to="/dashboard" replace />} />
              <Route path="dashboard" element={<Workspace />} />
              <Route path="reviews" element={<Reviews />} />
              <Route path="units" element={<Units />} />
              <Route path="members" element={<Members />} />
              <Route path="positions" element={<Positions />} />
              <Route path="platform/:section?" element={<Platform />} />
              <Route path="tasks" element={<Tasks />} />
              <Route path="events" element={<Events />} />
              <Route path="approvals" element={<Collective />} />
              <Route path="inbox" element={<InboxPage />} />
              <Route path="contribution" element={<Contribution />} />
              <Route path="decisions" element={<Decisions />} />
              <Route path="feed" element={<Feed />} />
              <Route path="channels" element={<Channels />} />
              <Route path="account" element={<AccountSecurity />} />
              <Route path="invitations" element={<Invitations />} />

              {/* Clean redirects for legacy retired routes */}
              <Route path="create-poll" element={<Navigate to="/decisions?create=1" replace />} />
              <Route path="drafts" element={<Navigate to="/decisions?view=draft" replace />} />
              <Route path="polls/:id/edit" element={<Navigate to="/decisions?view=draft" replace />} />
              <Route path="active" element={<Navigate to="/decisions" replace />} />
              <Route path="polls/:id" element={<Navigate to="/decisions" replace />} />
              <Route path="history" element={<Navigate to="/decisions?view=closed" replace />} />
              <Route path="messages" element={<Navigate to="/channels" replace />} />
              <Route path="messages/create" element={<Navigate to="/channels" replace />} />
              <Route path="messages/:id/edit" element={<Navigate to="/channels" replace />} />
              <Route path="tickets" element={<Navigate to="/inbox" replace />} />
              <Route path="tickets/:id" element={<Navigate to="/inbox" replace />} />
              <Route path="insights" element={<Navigate to="/members" replace />} />
              <Route path="profiles" element={<Navigate to="/members" replace />} />
              <Route path="logs" element={<Navigate to="/platform" replace />} />
              <Route path="shield" element={<Navigate to="/platform" replace />} />
              <Route path="admin-users" element={<Navigate to="/platform" replace />} />
              <Route path="settings/*" element={<Navigate to="/platform" replace />} />
            </Route>

            {/* fallback */}
            <Route path="*" element={<Navigate to="/dashboard" replace />} />
          </Routes>
        </Suspense>
      </ErrorBoundary>
    </BrowserRouter>
  );
}

export default App;
