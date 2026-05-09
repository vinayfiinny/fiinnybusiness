import { BrowserRouter, Routes, Route, Navigate } from 'react-router-dom';
import { AuthProvider, useAuth } from './contexts/AuthContext';
import { Sidebar } from './components/Sidebar';
import { LoginPage } from './pages/LoginPage';
import { DashboardPage } from './pages/DashboardPage';
import { ShopsPage } from './pages/ShopsPage';
import { ShopDetailPage } from './pages/ShopDetailPage';
import { AnalyticsPage } from './pages/AnalyticsPage';

function Layout() {
  return (
    <div style={{ display: 'flex', minHeight: '100vh', background: '#fbf9f7' }}>
      <Sidebar />
      <main style={{ flex: 1, overflowY: 'auto', background: '#fbf9f7' }}>
        <Routes>
          <Route path="/" element={<DashboardPage />} />
          <Route path="/shops" element={<ShopsPage />} />
          <Route path="/shops/:id" element={<ShopDetailPage />} />
          <Route path="/analytics" element={<AnalyticsPage />} />
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </main>
    </div>
  );
}

function AppInner() {
  const { user, loading } = useAuth();
  if (loading) {
    return (
      <div style={{ minHeight: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', background: '#fbf9f7' }}>
        <div style={{ color: '#42493e', fontSize: 14 }}>Loading...</div>
      </div>
    );
  }
  return user ? <Layout /> : <LoginPage />;
}

export default function App() {
  return (
    <BrowserRouter>
      <AuthProvider>
        <AppInner />
      </AuthProvider>
    </BrowserRouter>
  );
}
