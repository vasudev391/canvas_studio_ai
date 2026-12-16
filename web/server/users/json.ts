import type { User } from "../db/schema";

export const iso = (d: Date | null | undefined) => (d ? d.toISOString() : null);

/** The user as the API returns it (UserOut in the FastAPI backend). */
export function userJson(u: User) {
  return {
    id: u.id,
    name: u.name,
    email: u.email,
    role: u.role,
    status: u.status,
    department: u.department,
    must_change_password: u.must_change_password,
    last_login_at: iso(u.last_login_at),
    last_active_at: iso(u.last_active_at),
    created_at: iso(u.created_at),
  };
}
