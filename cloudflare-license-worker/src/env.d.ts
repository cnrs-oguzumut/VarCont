interface Env {
  STRIPE_WEBHOOK_SECRET?: string;
  LICENSE_SIGNING_PRIVATE_KEY: string;
  DOWNLOAD_HMAC_SECRET: string;
  RESEND_API_KEY?: string;
  ADMIN_SECRET?: string;
}
