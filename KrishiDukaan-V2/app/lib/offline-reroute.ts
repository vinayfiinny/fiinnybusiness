/**
 * Find the designated alternative store when an older cart contains an
 * in-store-only seller. Checkout asks the shopper to change stores in the cart
 * before paying so clients that write orders still use the correct seller.
 */
import { makeSellerMatcher } from './cart-pricing';

/** productId → the store (phone) that fulfils its online orders. */
export const OFFLINE_REROUTE: Readonly<Record<string, string>> = {
  // Karan Arjun Power Plus → KaranArjun Krushi Seva Kendra Nandgaon (owner's call, 26 Nov 2026)
  MhdOeDTFMn5065FvFeAM: '+918658031942',
};

const SELLER_PHONE_RE = /^(\+91)?[6-9]\d{9}$/;
const last10 = (v: unknown) => String(v ?? '').replace(/\D/g, '').slice(-10);

export type RerouteFacts = {
  productId: string;
  /** sellerPhone the client sent, else its sellerId ('' when none). */
  sentSeller: string;
  /**
   * Every seller identifier the client sent (sellerPhone AND sellerId). The
   * sent store's availability entry is found with all of them, exactly as
   * create-cart-order's own lookup does, so both pick the same entry when a
   * store is listed twice. Defaults to [sentSeller].
   */
  sentSellerIds?: Array<string | null | undefined>;
  /** The canonical product's availability[] entries. */
  availability: Array<Record<string, unknown>>;
  /** Account-level online delivery, as create-cart-order reads it. */
  accountOnline: (phone: string) => boolean;
};

/** An online store the shopper can select instead. */
export function rerouteTarget(f: RerouteFacts): string | null {
  const target = OFFLINE_REROUTE[f.productId];
  if (!target) return null;
  const sent = f.sentSeller.trim();
  // No seller sent: the server resolves the product owner itself — unchanged.
  if (!sent) return null;
  if (last10(sent) === last10(target)) return null;

  // Can the sent store deliver? Same two tests as create-cart-order's
  // eligibility check: account online AND its listing not isOnline:false.
  const sentEntry = f.availability.find(makeSellerMatcher([sent, ...(f.sentSellerIds ?? [])]));
  const sentListingOnline = sentEntry ? sentEntry.isOnline !== false : true;
  if (SELLER_PHONE_RE.test(sent) && f.accountOnline(sent) && sentListingOnline) return null;

  // Only move it to a target that can really take the order.
  const targetEntry = f.availability.find(makeSellerMatcher([target]));
  if (!targetEntry || targetEntry.isOnline === false) return null;
  if (String(targetEntry.stockLevel ?? '').toLowerCase().includes('out')) return null;
  if (!f.accountOnline(target)) return null;
  return target;
}
