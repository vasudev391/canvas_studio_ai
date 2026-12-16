import type { IconName } from "@/components/ui";

export const EXAMPLES: { name: string; detail: string; icon: IconName; prompt: string }[] = [
  { name: "Login with OTP", detail: "Phone number, 6-digit code, resend timer", icon: "lock", prompt: "A login screen with OTP: phone number field, Send OTP button, then a 6-digit code entry with a resend timer and an error state for a wrong code." },
  { name: "SIP calculator", detail: "Amount, years, return, growth chart", icon: "calc", prompt: "A SIP calculator: monthly amount, number of years and expected return as sliders, with the invested amount, gains and total value, and a growth chart." },
  { name: "Transaction history", detail: "Filters by date, type and amount", icon: "receipt", prompt: "A transaction history screen: list grouped by date, filters for date range, type and amount, a search box and an empty state." },
  { name: "Goal planner", detail: "Target amount, date and monthly saving", icon: "flag", prompt: "A goal planner: pick a goal, set the target amount and date, and see the monthly saving needed with a progress ring." },
  { name: "Portfolio dashboard", detail: "Total value, day change, holdings list", icon: "pie", prompt: "A portfolio dashboard: total value and day change at the top, an allocation donut, and a holdings list with gain or loss per fund." },
  { name: "KYC onboarding", detail: "PAN, Aadhaar, selfie, 4 steps", icon: "badge", prompt: "A 4-step KYC onboarding flow: PAN, Aadhaar with OTP, selfie capture and review, with a progress bar and clear error messages." },
  { name: "Fund details", detail: "NAV chart, returns, risk, Invest button", icon: "chart", prompt: "A mutual fund details screen: NAV chart with 1M/1Y/5Y tabs, returns, risk level, fund manager, expense ratio and a sticky Invest button." },
  { name: "Bill payments", detail: "Billers, saved cards, payment status", icon: "card", prompt: "A bill payments screen: categories of billers, saved billers, amount due, pay with a saved card and a success or failure status." },
];
