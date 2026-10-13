import { cache } from "react";
import { notFound, redirect } from "next/navigation";
import type { Metadata } from "next";
import Link from "next/link";
import {
  collection,
  doc,
  getDoc,
  getDocs,
  limit,
  query,
  where,
} from "firebase/firestore/lite";
import { getClientDb } from "../../lib/firebase-client-server";
import { sharePhone } from "../../lib/share-links";
import { buildProductSlug } from "../../lib/seo/products-server";
import { countBrandProducts, fetchBrandProductsPage } from "../../lib/brand-products";
import BrandView from "../../views/BrandView";
import type {
  ManufacturerBrandData,
  BrandProductSummary,
  BrandRetailerSummary,
  BrandPageCustomization,
} from "../../dashboard/_lib/brand-page-types";
import { assembleBrandData } from "../../dashboard/_lib/brand-page-types";
import type { MarketplaceProduct } from "../../../types/product";

// Cached for 5 minutes, then rebuilt in the background on the next visit
// (stale-while-revalidate). Every visitor used to wait for a fresh server
// render with ~8 database calls, 2.5–15 s on the live site. The content is
// public and the same for everyone, so a brand's edits simply show within
// 5 minutes. Store pages use the same approach (revalidate = 3600).
export const revalidate = 300;

const SITE_URL =
  process.env.NEXT_PUBLIC_SITE_URL?.replace(/\/$/, "") || "https://krishidukan.com";

interface PageProps {
  params: Promise<{ slug: string }>;
}

// ─── Data fetching ────────────────────────────────────────────────────────────

// cache(): generateMetadata and the page both need this; one lookup per request.
const resolveSlugToPhone = cache(async (slug: string): Promise<string | null> => {
  const db = getClientDb();
  // A shared brand link (app/lib/share-links.ts) carries the phone instead of
  // the slug: /brand/+919876543210. The page itself redirects it to the slug.
  const phone = sharePhone(decodeURIComponent(slug));
  if (phone) {
    const snap = await getDoc(doc(db, "manufacturers", phone));
    return snap.exists() ? phone : null;
  }
  const snap = await getDocs(
    query(collection(db, "manufacturers"), where("slug", "==", slug), limit(1)),
  );
  if (snap.empty) return null;
  return snap.docs[0].id;
});

/** manufacturers/{phone} + brandPages/{phone}, read once per request for metadata and page. */
const getBrandDocs = cache(async (phone: string) => {
  const db = getClientDb();
  const [mfrSnap, brandSnap] = await Promise.all([
    getDoc(doc(db, "manufacturers", phone)),
    getDoc(doc(db, "brandPages", phone)),
  ]);
  return { mfrSnap, brandSnap };
});

async function fetchPageData(manufacturerPhone: string): Promise<{
  brand: ManufacturerBrandData;
  products: BrandProductSummary[];
  marketProducts: MarketplaceProduct[];
  retailers: BrandRetailerSummary[];
  totalProducts: number;
  nextCursor: string | null;
} | null> {
  const db = getClientDb();

  // Everything that only needs the phone starts at once. These used to run
  // one after another (profile → brand page → products → ratings), each
  // waiting on the last.
  const [{ mfrSnap, brandSnap: brandByPhone }, retailerDocsSnap, page, totalProducts] = await Promise.all([
    getBrandDocs(manufacturerPhone),
    // Fetch ALL linked retailer mirror docs — no limit, subcollection is scoped to one manufacturer.
    getDocs(collection(db, "manufacturers", manufacturerPhone, "retailers")),
    // The brand's own catalog, first page only (app/lib/brand-products.ts):
    // 12 products plus their marketplace cards; the rest load on demand
    // through /api/brand/products.
    fetchBrandProductsPage(manufacturerPhone),
    countBrandProducts(manufacturerPhone),
  ]);

  if (!mfrSnap.exists()) return null;

  const mfrData = mfrSnap.data() as Record<string, unknown>;
  const uid = String(mfrData.uid ?? mfrData.manufacturerId ?? "");

  // Brand page may be stored under phone (canonical) or uid (when manufacturer dashboard saved
  // before uidIndex was created for the account). Try phone first, then uid as fallback.
  let brandSnap = brandByPhone;
  if (!brandSnap.exists() && uid && uid !== manufacturerPhone) {
    brandSnap = await getDoc(doc(db, "brandPages", uid));
  }

  const customization = brandSnap.exists()
    ? (brandSnap.data() as Partial<BrandPageCustomization>)
    : null;

  const brand = assembleBrandData(manufacturerPhone, mfrData, customization);

  const products: BrandProductSummary[] = page.products;
  const marketProducts: MarketplaceProduct[] = page.marketProducts;
  const nextCursor = page.nextCursor;

  // ── Retailers: build summaries, enriching from retailers/{docId} when mirror lacks geo ──
  function parseGeo(g: unknown): { latitude: number; longitude: number } | null {
    if (!g || typeof g !== "object") return null;
    const { latitude, longitude } = g as { latitude?: number; longitude?: number };
    return typeof latitude === "number" && typeof longitude === "number"
      ? { latitude, longitude }
      : null;
  }

  // Match Retailer Network dashboard logic: exclude only explicitly revoked/removed/inactive
  // entries. "invited" retailers (pending claim) are visible — they appear in the dashboard too.
  const activeMirrors = retailerDocsSnap.docs.filter((d) => {
    const r = d.data() as Record<string, unknown>;
    const status = String(r.status ?? "invited");
    const onboarding = String(r.onboardingStatus ?? "active");
    return (
      status !== "revoked" &&
      onboarding !== "removed" &&
      onboarding !== "inactive"
    );
  });

  // Debug: log mirror counts server-side so mismatches are visible in server logs.
  console.log(
    `[BrandPage] ${manufacturerPhone} — subcollection docs: ${retailerDocsSnap.docs.length}, ` +
    `after filter: ${activeMirrors.length}`,
  );

  // For each mirror, fetch the full retailers/{docId} profile in parallel to get geo/address.
  // retailerDocId field in the mirror points to the correct doc in the retailers collection.
  // Process all filtered mirrors — no cap, subcollection is fetched in full.
  const retailers: BrandRetailerSummary[] = await Promise.all(
    activeMirrors.map(async (d) => {
      const r = d.data() as Record<string, unknown>;
      const mirrorAddr = (r.address ?? {}) as Record<string, unknown>;
      const mirrorGeo = parseGeo(r.geo);
      const shopName = String(r.shopName ?? r.ownerName ?? "");
      const ownerName = String(r.ownerName ?? "");

      const mirrorLogo = String(r.logo ?? "");

      // If mirror already has both geo and city, use it directly
      if (mirrorGeo && mirrorAddr.city) {
        return {
          phone: d.id,
          secondaryPhone: String(r.secondaryPhone ?? ""),
          shopName,
          ownerName,
          address: {
            city: String(mirrorAddr.city ?? ""),
            state: String(mirrorAddr.state ?? ""),
            line1: String(mirrorAddr.line1 ?? ""),
          },
          geo: mirrorGeo,
          logo: mirrorLogo || undefined,
        };
      }

      // Slow path: fetch the retailer's global profile to get address/geo.
      // Try retailers/{docId} first (may be stored as E164 "+91…" or bare 10-digit).
      // Fall back to profiles/{docId} which is always publicly readable.
      const retailerDocId = String(r.retailerDocId ?? d.id);
      // Derive the alternate phone format so we catch both stored forms.
      const altRetailerId = retailerDocId.startsWith("+91")
        ? retailerDocId.slice(3)
        : `+91${retailerDocId}`;

      const tryFetch = async (id: string) => {
        try {
          const snap = await getDoc(doc(db, "retailers", id));
          if (snap.exists()) return snap.data() as Record<string, unknown>;
        } catch { /* fall through */ }
        return null;
      };

      const tryProfileFetch = async (id: string) => {
        try {
          const snap = await getDoc(doc(db, "profiles", id));
          if (snap.exists()) return snap.data() as Record<string, unknown>;
        } catch { /* fall through */ }
        return null;
      };

      const rd =
        (await tryFetch(retailerDocId)) ??
        (retailerDocId !== altRetailerId ? await tryFetch(altRetailerId) : null) ??
        (await tryProfileFetch(retailerDocId)) ??
        (retailerDocId !== altRetailerId ? await tryProfileFetch(altRetailerId) : null);

      if (rd) {
        const rdAddr = (rd.address ?? {}) as Record<string, unknown>;
        return {
          phone: d.id,
          secondaryPhone: String(rd.secondaryPhone ?? r.secondaryPhone ?? ""),
          shopName: shopName || String(rd.shopName ?? rd.businessName ?? rd.ownerName ?? ""),
          ownerName: ownerName || String(rd.ownerName ?? ""),
          address: {
            city: String(rdAddr.city ?? rd.city ?? mirrorAddr.city ?? ""),
            state: String(rdAddr.state ?? rd.state ?? mirrorAddr.state ?? ""),
            line1: String(rdAddr.line1 ?? mirrorAddr.line1 ?? ""),
          },
          geo: parseGeo(rd.geo) ?? mirrorGeo,
          logo: String(rd.logo ?? "") || mirrorLogo || undefined,
        };
      }

      return {
        phone: d.id,
        secondaryPhone: String(r.secondaryPhone ?? ""),
        shopName,
        ownerName,
        address: {
          city: String(mirrorAddr.city ?? ""),
          state: String(mirrorAddr.state ?? ""),
          line1: String(mirrorAddr.line1 ?? ""),
        },
        geo: mirrorGeo,
        logo: mirrorLogo || undefined,
      };
    }),
  );

  return { brand, products, marketProducts, retailers, totalProducts, nextCursor };
}

// ─── Metadata ─────────────────────────────────────────────────────────────────

export async function generateMetadata({ params }: PageProps): Promise<Metadata> {
  const { slug } = await params;
  const phone = await resolveSlugToPhone(slug);
  if (!phone) return { title: "Brand Not Found" };

  const { mfrSnap: snap, brandSnap } = await getBrandDocs(phone);

  if (!snap.exists()) return { title: "Brand Not Found" };

  const d = snap.data() as Record<string, unknown>;
  const name = String(d.businessName ?? d.ownerName ?? "Brand");
  const tagline = brandSnap.exists() ? String(brandSnap.data()?.tagline ?? "") : "";

  // Bare name — the "%s | KrishiDukan" template in app/layout.tsx appends the
  // brand. shareTitle carries it explicitly for openGraph/twitter, which the
  // template does not apply to.
  const brandTitle = name;
  const shareTitle = `${name} | KrishiDukan`;
  const brandDescription =
    tagline ||
    `${name} — verified manufacturer on KrishiDukan. View products and find nearby stores.`;
  return {
    title: brandTitle,
    description: brandDescription,
    alternates: { canonical: `${SITE_URL}/brand/${slug}` },
    openGraph: {
      title: shareTitle,
      description: tagline || `${name} — verified manufacturer on KrishiDukan.`,
      images: [{ url: "/images/og-default.png", width: 1200, height: 630 }],
    },
    twitter: {
      card: "summary_large_image",
      title: shareTitle,
      description: brandDescription,
      images: ["/images/og-default.png"],
    },
  };
}

// ─── Page ─────────────────────────────────────────────────────────────────────

export default async function BrandPage({ params }: PageProps) {
  const { slug } = await params;
  const phone = await resolveSlugToPhone(slug);
  if (!phone) notFound();

  const data = await fetchPageData(phone);
  if (!data) notFound();

  // Shared link by phone: show the brand at its usual address when it has one.
  if (sharePhone(decodeURIComponent(slug)) && data.brand.slug && data.brand.slug !== slug) {
    redirect(`/brand/${encodeURIComponent(data.brand.slug)}`);
  }

  return (
    <main>
      {/* Server-rendered product links — crawlable by Google, hidden visually.
          BrandView renders the interactive product grid for users. */}
      {data.products.length > 0 && (
        <nav aria-label="Brand products" className="sr-only">
          <ul>
            {data.products.map((p) => (
              <li key={p.id}>
                <Link href={`/products/${buildProductSlug(p.name, p.id)}`}>
                  {p.name}
                </Link>
              </li>
            ))}
          </ul>
        </nav>
      )}
      <BrandView
        brand={data.brand}
        products={data.products}
        marketProducts={data.marketProducts}
        retailers={data.retailers}
        totalProducts={data.totalProducts}
        nextCursor={data.nextCursor}
      />
    </main>
  );
}
