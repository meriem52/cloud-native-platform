import { DailyChart } from "./components/DailyChart";
import { Shop } from "./components/Shop";
import { SummaryCards } from "./components/SummaryCards";
import { TopProducts } from "./components/TopProducts";

export function App() {
  return (
    <>
      <header className="topbar">
        <h1>ShopFlow</h1>
        <span className="muted">Console des ventes</span>
      </header>
      <main>
        <SummaryCards />
        <div className="grid">
          <DailyChart />
          <TopProducts />
        </div>
        <Shop />
      </main>
    </>
  );
}
