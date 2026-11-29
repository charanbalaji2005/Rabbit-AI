CREATE EXTENSION IF NOT EXISTS vector;--> statement-breakpoint
CREATE TABLE "free_usage" (
	"user_id" text NOT NULL,
	"day" date NOT NULL,
	"count" integer DEFAULT 0 NOT NULL,
	CONSTRAINT "free_usage_user_id_day_pk" PRIMARY KEY("user_id","day")
);
--> statement-breakpoint
CREATE TABLE "learning_events" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"agent_id" uuid NOT NULL,
	"user_id" text NOT NULL,
	"type" text NOT NULL,
	"summary" text NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE TABLE "resume_grades" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"user_id" text NOT NULL,
	"agent_id" uuid,
	"file_name" text NOT NULL,
	"resume_text" text NOT NULL,
	"job_description" text,
	"github_username" text,
	"result" jsonb NOT NULL,
	"overall" integer NOT NULL,
	"corrected_overall" integer,
	"correction_note" text,
	"provider" text NOT NULL,
	"model" text NOT NULL,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
ALTER TABLE "agent_api_keys" ADD COLUMN "scopes" jsonb DEFAULT '["chat"]'::jsonb NOT NULL;--> statement-breakpoint
ALTER TABLE "agent_api_keys" ADD COLUMN "settings" jsonb DEFAULT '{}'::jsonb NOT NULL;--> statement-breakpoint
ALTER TABLE "agent_api_keys" ADD COLUMN "expires_at" timestamp with time zone;--> statement-breakpoint
ALTER TABLE "agent_memories" ADD COLUMN "status" text DEFAULT 'active' NOT NULL;--> statement-breakpoint
ALTER TABLE "agent_memories" ADD COLUMN "reason" text;--> statement-breakpoint
ALTER TABLE "agent_memories" ADD COLUMN "confidence" real DEFAULT 1 NOT NULL;--> statement-breakpoint
ALTER TABLE "agent_memories" ADD COLUMN "pinned" boolean DEFAULT false NOT NULL;--> statement-breakpoint
ALTER TABLE "agent_memories" ADD COLUMN "embedding" vector(768);--> statement-breakpoint
ALTER TABLE "agents" ADD COLUMN "learning_mode" text DEFAULT 'adaptive' NOT NULL;--> statement-breakpoint
ALTER TABLE "agents" ADD COLUMN "avatar_style" text DEFAULT 'sphere' NOT NULL;--> statement-breakpoint
ALTER TABLE "agents" ADD COLUMN "web_search" text DEFAULT 'auto' NOT NULL;--> statement-breakpoint
ALTER TABLE "knowledge_chunks" ADD COLUMN "ordinal" integer DEFAULT 0 NOT NULL;--> statement-breakpoint
ALTER TABLE "knowledge_chunks" ADD COLUMN "embedding" vector(768);--> statement-breakpoint
ALTER TABLE "usage_logs" ADD COLUMN "api_key_id" uuid;--> statement-breakpoint
ALTER TABLE "free_usage" ADD CONSTRAINT "free_usage_user_id_user_id_fk" FOREIGN KEY ("user_id") REFERENCES "public"."user"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "learning_events" ADD CONSTRAINT "learning_events_agent_id_agents_id_fk" FOREIGN KEY ("agent_id") REFERENCES "public"."agents"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "learning_events" ADD CONSTRAINT "learning_events_user_id_user_id_fk" FOREIGN KEY ("user_id") REFERENCES "public"."user"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "resume_grades" ADD CONSTRAINT "resume_grades_user_id_user_id_fk" FOREIGN KEY ("user_id") REFERENCES "public"."user"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "resume_grades" ADD CONSTRAINT "resume_grades_agent_id_agents_id_fk" FOREIGN KEY ("agent_id") REFERENCES "public"."agents"("id") ON DELETE set null ON UPDATE no action;--> statement-breakpoint
CREATE INDEX "learning_events_agent_idx" ON "learning_events" USING btree ("agent_id","created_at");--> statement-breakpoint
CREATE INDEX "resume_grades_user_idx" ON "resume_grades" USING btree ("user_id","created_at");--> statement-breakpoint
CREATE INDEX "knowledge_chunks_embedding_idx" ON "knowledge_chunks" USING hnsw ("embedding" vector_cosine_ops);--> statement-breakpoint
CREATE INDEX "usage_logs_key_idx" ON "usage_logs" USING btree ("api_key_id","created_at");