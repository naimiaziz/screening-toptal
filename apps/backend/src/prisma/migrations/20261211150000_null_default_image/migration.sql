-- No default avatar URL in the database: the RealWorld spec returns image = null for a user
-- without one, and the frontend shows its own /assets/default-avatar.svg. The old default
-- pointed to api.realworld.io, which no longer serves images (broken avatars).
-- Expand-safe: the running release never relies on the default (it only reads the column).
ALTER TABLE "User" ALTER COLUMN "image" DROP DEFAULT;

UPDATE "User" SET "image" = NULL
WHERE "image" IN (
  'https://api.realworld.io/images/smiley-cyrus.jpeg',
  'https://realworld-temp-api.herokuapp.com/images/smiley-cyrus.jpeg'
);
