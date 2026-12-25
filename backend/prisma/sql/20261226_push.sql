CREATE TABLE "PushSubscription" (
  "endpoint" TEXT PRIMARY KEY,
  "userId" TEXT NOT NULL REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE,
  "surface" TEXT NOT NULL CHECK ("surface" IN ('resident','panel')),
  "p256dh" TEXT NOT NULL,
  "auth" TEXT NOT NULL,
  "updatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX "PushSubscription_userId_idx" ON "PushSubscription" ("userId");
