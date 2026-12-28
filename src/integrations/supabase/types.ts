export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "12.2.3"
  }
  public: {
    Tables: {
      api_key_usage_log: {
        Row: {
          api_key_id: string
          business_id: string
          created_at: string
          endpoint: string
          id: string
          ip: string | null
          method: string
          status_code: number | null
          user_agent: string | null
        }
        Insert: {
          api_key_id: string
          business_id: string
          created_at?: string
          endpoint: string
          id?: string
          ip?: string | null
          method?: string
          status_code?: number | null
          user_agent?: string | null
        }
        Update: {
          api_key_id?: string
          business_id?: string
          created_at?: string
          endpoint?: string
          id?: string
          ip?: string | null
          method?: string
          status_code?: number | null
          user_agent?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "api_key_usage_log_api_key_id_fkey"
            columns: ["api_key_id"]
            isOneToOne: false
            referencedRelation: "api_keys"
            referencedColumns: ["id"]
          },
        ]
      }
      api_keys: {
        Row: {
          business_id: string
          created_at: string
          created_by: string
          expires_at: string | null
          id: string
          key_hash: string
          key_prefix: string
          last_used_at: string | null
          name: string
          rate_limit_per_min: number
          revoked_at: string | null
          scope: string
          updated_at: string
        }
        Insert: {
          business_id: string
          created_at?: string
          created_by: string
          expires_at?: string | null
          id?: string
          key_hash: string
          key_prefix: string
          last_used_at?: string | null
          name: string
          rate_limit_per_min?: number
          revoked_at?: string | null
          scope?: string
          updated_at?: string
        }
        Update: {
          business_id?: string
          created_at?: string
          created_by?: string
          expires_at?: string | null
          id?: string
          key_hash?: string
          key_prefix?: string
          last_used_at?: string | null
          name?: string
          rate_limit_per_min?: number
          revoked_at?: string | null
          scope?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "api_keys_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "api_keys_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      audit_logs: {
        Row: {
          action_type: string
          business_id: string | null
          created_at: string
          details: Json | null
          id: string
          ip_address: unknown
          target_id: string | null
          target_type: string | null
          timestamp: string
          user_agent: string | null
          user_id: string | null
        }
        Insert: {
          action_type: string
          business_id?: string | null
          created_at?: string
          details?: Json | null
          id?: string
          ip_address?: unknown
          target_id?: string | null
          target_type?: string | null
          timestamp?: string
          user_agent?: string | null
          user_id?: string | null
        }
        Update: {
          action_type?: string
          business_id?: string | null
          created_at?: string
          details?: Json | null
          id?: string
          ip_address?: unknown
          target_id?: string | null
          target_type?: string | null
          timestamp?: string
          user_agent?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "audit_logs_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "audit_logs_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      automation_outbox: {
        Row: {
          business_id: string
          created_at: string
          event_type: string
          id: string
          payload: Json
          processed_at: string | null
          product_id: string
        }
        Insert: {
          business_id: string
          created_at?: string
          event_type: string
          id?: string
          payload: Json
          processed_at?: string | null
          product_id: string
        }
        Update: {
          business_id?: string
          created_at?: string
          event_type?: string
          id?: string
          payload?: Json
          processed_at?: string | null
          product_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "automation_outbox_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "automation_outbox_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "automation_outbox_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      billing_events: {
        Row: {
          business_id: string | null
          created_at: string
          event_type: string
          id: string
          metadata: Json
          new_status: string | null
          old_status: string | null
          source: string
          user_id: string | null
        }
        Insert: {
          business_id?: string | null
          created_at?: string
          event_type: string
          id?: string
          metadata?: Json
          new_status?: string | null
          old_status?: string | null
          source?: string
          user_id?: string | null
        }
        Update: {
          business_id?: string | null
          created_at?: string
          event_type?: string
          id?: string
          metadata?: Json
          new_status?: string | null
          old_status?: string | null
          source?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "billing_events_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "billing_events_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      brands: {
        Row: {
          created_at: string
          id: string
          name: string
          tier: string
        }
        Insert: {
          created_at?: string
          id?: string
          name: string
          tier: string
        }
        Update: {
          created_at?: string
          id?: string
          name?: string
          tier?: string
        }
        Relationships: []
      }
      business_categories: {
        Row: {
          created_at: string | null
          id: string
          name: string
          updated_at: string | null
        }
        Insert: {
          created_at?: string | null
          id?: string
          name: string
          updated_at?: string | null
        }
        Update: {
          created_at?: string | null
          id?: string
          name?: string
          updated_at?: string | null
        }
        Relationships: []
      }
      business_channels: {
        Row: {
          business_id: string
          created_at: string
          id: string
          last_error: string | null
          last_health_check_at: string | null
          phone_number: string | null
          phone_number_id: string
          provider: string
          status: string
          updated_at: string
          waba_id: string
          webhook_verify_token: string
        }
        Insert: {
          business_id: string
          created_at?: string
          id?: string
          last_error?: string | null
          last_health_check_at?: string | null
          phone_number?: string | null
          phone_number_id: string
          provider?: string
          status?: string
          updated_at?: string
          waba_id: string
          webhook_verify_token?: string
        }
        Update: {
          business_id?: string
          created_at?: string
          id?: string
          last_error?: string | null
          last_health_check_at?: string | null
          phone_number?: string | null
          phone_number_id?: string
          provider?: string
          status?: string
          updated_at?: string
          waba_id?: string
          webhook_verify_token?: string
        }
        Relationships: [
          {
            foreignKeyName: "business_channels_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "business_channels_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      business_users: {
        Row: {
          business_id: string
          id: string
          joined_at: string | null
          role: string
          status: string
          user_id: string
        }
        Insert: {
          business_id: string
          id?: string
          joined_at?: string | null
          role: string
          status: string
          user_id: string
        }
        Update: {
          business_id?: string
          id?: string
          joined_at?: string | null
          role?: string
          status?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "business_users_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "business_users_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      businesses: {
        Row: {
          address: string | null
          admin_note: string | null
          avg_monthly_revenue: number | null
          business_category_id: string | null
          business_email: string | null
          business_identity_hash: string | null
          business_type: string | null
          created_at: string | null
          deleted_at: string | null
          employee_count: number | null
          id: string
          industry: string | null
          is_test: boolean
          logo_url: string | null
          name: string
          official_email: string | null
          onboarding_completed: boolean
          owner_id: string
          phone: string | null
          phone_verified_at: string | null
          plan_id: string | null
          tax_id: string | null
          updated_at: string | null
          verified_phone_e164: string | null
        }
        Insert: {
          address?: string | null
          admin_note?: string | null
          avg_monthly_revenue?: number | null
          business_category_id?: string | null
          business_email?: string | null
          business_identity_hash?: string | null
          business_type?: string | null
          created_at?: string | null
          deleted_at?: string | null
          employee_count?: number | null
          id?: string
          industry?: string | null
          is_test?: boolean
          logo_url?: string | null
          name: string
          official_email?: string | null
          onboarding_completed?: boolean
          owner_id: string
          phone?: string | null
          phone_verified_at?: string | null
          plan_id?: string | null
          tax_id?: string | null
          updated_at?: string | null
          verified_phone_e164?: string | null
        }
        Update: {
          address?: string | null
          admin_note?: string | null
          avg_monthly_revenue?: number | null
          business_category_id?: string | null
          business_email?: string | null
          business_identity_hash?: string | null
          business_type?: string | null
          created_at?: string | null
          deleted_at?: string | null
          employee_count?: number | null
          id?: string
          industry?: string | null
          is_test?: boolean
          logo_url?: string | null
          name?: string
          official_email?: string | null
          onboarding_completed?: boolean
          owner_id?: string
          phone?: string | null
          phone_verified_at?: string | null
          plan_id?: string | null
          tax_id?: string | null
          updated_at?: string | null
          verified_phone_e164?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "businesses_business_category_id_fkey"
            columns: ["business_category_id"]
            isOneToOne: false
            referencedRelation: "business_categories"
            referencedColumns: ["id"]
          },
        ]
      }
      categories: {
        Row: {
          business_id: string | null
          created_at: string | null
          description: string | null
          id: string
          name: string
          updated_at: string | null
        }
        Insert: {
          business_id?: string | null
          created_at?: string | null
          description?: string | null
          id?: string
          name: string
          updated_at?: string | null
        }
        Update: {
          business_id?: string | null
          created_at?: string | null
          description?: string | null
          id?: string
          name?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "categories_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "categories_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      category_supplier_preferences: {
        Row: {
          business_id: string
          category_id: string
          created_at: string
          id: string
          priority: number
          supplier_id: string
        }
        Insert: {
          business_id: string
          category_id: string
          created_at?: string
          id?: string
          priority?: number
          supplier_id: string
        }
        Update: {
          business_id?: string
          category_id?: string
          created_at?: string
          id?: string
          priority?: number
          supplier_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "category_supplier_preferences_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "category_supplier_preferences_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "category_supplier_preferences_category_id_fkey"
            columns: ["category_id"]
            isOneToOne: false
            referencedRelation: "product_categories"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "category_supplier_preferences_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "category_supplier_preferences_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      emails: {
        Row: {
          created_at: string
          email: string
          id: string
          user_id: string | null
        }
        Insert: {
          created_at?: string
          email: string
          id?: string
          user_id?: string | null
        }
        Update: {
          created_at?: string
          email?: string
          id?: string
          user_id?: string | null
        }
        Relationships: []
      }
      // Hand-written from the applied docs/v2/production-upgrade SQL.
      // supabase gen types was not available in this session, so this block was not generated.
      employees: {
        Row: {
          business_id: string
          created_at: string
          created_by: string
          display_name: string
          id: string
          is_active: boolean
          updated_at: string
        }
        Insert: {
          business_id: string
          created_at?: string
          created_by?: string
          display_name: string
          id?: string
          is_active?: boolean
          updated_at?: string
        }
        Update: {
          business_id?: string
          created_at?: string
          created_by?: string
          display_name?: string
          id?: string
          is_active?: boolean
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "employees_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "employees_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      import_cost_adjustments: {
        Row: {
          actor_user_id: string | null
          applied_amount_ils: number
          business_id: string
          created_at: string
          final_unit_cost_ils: number
          id: string
          import_order_id: string
          import_order_item_id: string
          product_cost_after_ils: number
          product_cost_before_ils: number
          product_id: string
          provisional_unit_cost_ils: number
          quantity_applied: number
          quantity_on_hand_at_close: number
          reason: string
          received_quantity: number
          total_variance_ils: number
          unabsorbed_amount_ils: number
          unit_variance_ils: number
        }
        Insert: {
          actor_user_id?: string | null
          applied_amount_ils: number
          business_id: string
          created_at?: string
          final_unit_cost_ils: number
          id?: string
          import_order_id: string
          import_order_item_id: string
          product_cost_after_ils: number
          product_cost_before_ils: number
          product_id: string
          provisional_unit_cost_ils: number
          quantity_applied: number
          quantity_on_hand_at_close: number
          reason?: string
          received_quantity: number
          total_variance_ils: number
          unabsorbed_amount_ils: number
          unit_variance_ils: number
        }
        Update: {
          actor_user_id?: string | null
          applied_amount_ils?: number
          business_id?: string
          created_at?: string
          final_unit_cost_ils?: number
          id?: string
          import_order_id?: string
          import_order_item_id?: string
          product_cost_after_ils?: number
          product_cost_before_ils?: number
          product_id?: string
          provisional_unit_cost_ils?: number
          quantity_applied?: number
          quantity_on_hand_at_close?: number
          reason?: string
          received_quantity?: number
          total_variance_ils?: number
          unabsorbed_amount_ils?: number
          unit_variance_ils?: number
        }
        Relationships: [
          {
            foreignKeyName: "import_cost_adjustments_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_cost_adjustments_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_cost_adjustments_import_order_id_fkey"
            columns: ["import_order_id"]
            isOneToOne: false
            referencedRelation: "import_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_cost_adjustments_import_order_item_id_fkey"
            columns: ["import_order_item_id"]
            isOneToOne: false
            referencedRelation: "import_order_items"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_cost_adjustments_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      import_costs: {
        Row: {
          amount: number
          amount_ils: number | null
          business_id: string
          category: string
          cost_date: string | null
          cost_state: string
          created_at: string
          created_by: string
          currency_code: string
          description: string | null
          effective_amount_ils: number | null
          exchange_rate_to_ils: number | null
          final_amount: number | null
          final_amount_ils: number | null
          final_cost_date: string | null
          final_exchange_rate_to_ils: number | null
          final_invoice_reference: string | null
          finalized_at: string | null
          finalized_by: string | null
          id: string
          import_order_id: string
          invoice_reference: string | null
          notes: string | null
          service_provider_supplier_id: string | null
          updated_at: string
          variance_ils: number | null
          variance_percent: number | null
        }
        Insert: {
          amount: number
          amount_ils?: number | null
          business_id: string
          category: string
          cost_date?: string | null
          cost_state?: string
          created_at?: string
          created_by?: string
          currency_code?: string
          description?: string | null
          effective_amount_ils?: number | null
          exchange_rate_to_ils?: number | null
          final_amount?: number | null
          final_amount_ils?: number | null
          final_cost_date?: string | null
          final_exchange_rate_to_ils?: number | null
          final_invoice_reference?: string | null
          finalized_at?: string | null
          finalized_by?: string | null
          id?: string
          import_order_id: string
          invoice_reference?: string | null
          notes?: string | null
          service_provider_supplier_id?: string | null
          updated_at?: string
          variance_ils?: number | null
          variance_percent?: number | null
        }
        Update: {
          amount?: number
          amount_ils?: number | null
          business_id?: string
          category?: string
          cost_date?: string | null
          cost_state?: string
          created_at?: string
          created_by?: string
          currency_code?: string
          description?: string | null
          effective_amount_ils?: number | null
          exchange_rate_to_ils?: number | null
          final_amount?: number | null
          final_amount_ils?: number | null
          final_cost_date?: string | null
          final_exchange_rate_to_ils?: number | null
          final_invoice_reference?: string | null
          finalized_at?: string | null
          finalized_by?: string | null
          id?: string
          import_order_id?: string
          invoice_reference?: string | null
          notes?: string | null
          service_provider_supplier_id?: string | null
          updated_at?: string
          variance_ils?: number | null
          variance_percent?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "import_costs_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_costs_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_costs_import_order_id_fkey"
            columns: ["import_order_id"]
            isOneToOne: false
            referencedRelation: "import_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_costs_service_provider_supplier_id_fkey"
            columns: ["service_provider_supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_costs_service_provider_supplier_id_fkey"
            columns: ["service_provider_supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      import_documents: {
        Row: {
          business_id: string
          created_at: string
          document_type: string
          file_size: number | null
          id: string
          import_order_id: string
          mime_type: string | null
          original_filename: string
          storage_path: string
          uploaded_by: string
        }
        Insert: {
          business_id: string
          created_at?: string
          document_type: string
          file_size?: number | null
          id?: string
          import_order_id: string
          mime_type?: string | null
          original_filename: string
          storage_path: string
          uploaded_by?: string
        }
        Update: {
          business_id?: string
          created_at?: string
          document_type?: string
          file_size?: number | null
          id?: string
          import_order_id?: string
          mime_type?: string | null
          original_filename?: string
          storage_path?: string
          uploaded_by?: string
        }
        Relationships: [
          {
            foreignKeyName: "import_documents_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_documents_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_documents_import_order_id_fkey"
            columns: ["import_order_id"]
            isOneToOne: false
            referencedRelation: "import_orders"
            referencedColumns: ["id"]
          },
        ]
      }
      import_events: {
        Row: {
          actor_user_id: string | null
          business_id: string
          created_at: string
          event_type: string
          id: string
          import_order_id: string
          metadata: Json
        }
        Insert: {
          actor_user_id?: string | null
          business_id: string
          created_at?: string
          event_type: string
          id?: string
          import_order_id: string
          metadata?: Json
        }
        Update: {
          actor_user_id?: string | null
          business_id?: string
          created_at?: string
          event_type?: string
          id?: string
          import_order_id?: string
          metadata?: Json
        }
        Relationships: [
          {
            foreignKeyName: "import_events_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_events_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_events_import_order_id_fkey"
            columns: ["import_order_id"]
            isOneToOne: false
            referencedRelation: "import_orders"
            referencedColumns: ["id"]
          },
        ]
      }
      import_order_items: {
        Row: {
          brand_id: string | null
          business_id: string
          created_at: string
          currency_code: string
          expected_unit_cost_ils: number | null
          id: string
          import_order_id: string
          item_status: string
          local_alternative_unit_cost_ils: number | null
          manufacturer_name: string | null
          model_name: string | null
          not_arriving_quantity: number
          ordered_quantity: number
          planned_sale_price_ils: number | null
          product_description: string
          product_id: string | null
          received_quantity: number
          shortage_notes: string | null
          shortage_resolution: string
          shortage_resolved_at: string | null
          shortage_resolved_by: string | null
          size_label: string | null
          supplier_sku: string | null
          supplier_unit_cost: number
          updated_at: string
        }
        Insert: {
          brand_id?: string | null
          business_id: string
          created_at?: string
          currency_code?: string
          expected_unit_cost_ils?: number | null
          id?: string
          import_order_id: string
          item_status?: string
          local_alternative_unit_cost_ils?: number | null
          manufacturer_name?: string | null
          model_name?: string | null
          not_arriving_quantity?: number
          ordered_quantity: number
          planned_sale_price_ils?: number | null
          product_description: string
          product_id?: string | null
          received_quantity?: number
          shortage_notes?: string | null
          shortage_resolution?: string
          shortage_resolved_at?: string | null
          shortage_resolved_by?: string | null
          size_label?: string | null
          supplier_sku?: string | null
          supplier_unit_cost?: number
          updated_at?: string
        }
        Update: {
          brand_id?: string | null
          business_id?: string
          created_at?: string
          currency_code?: string
          expected_unit_cost_ils?: number | null
          id?: string
          import_order_id?: string
          item_status?: string
          local_alternative_unit_cost_ils?: number | null
          manufacturer_name?: string | null
          model_name?: string | null
          not_arriving_quantity?: number
          ordered_quantity?: number
          planned_sale_price_ils?: number | null
          product_description?: string
          product_id?: string | null
          received_quantity?: number
          shortage_notes?: string | null
          shortage_resolution?: string
          shortage_resolved_at?: string | null
          shortage_resolved_by?: string | null
          size_label?: string | null
          supplier_sku?: string | null
          supplier_unit_cost?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "import_order_items_brand_id_fkey"
            columns: ["brand_id"]
            isOneToOne: false
            referencedRelation: "brands"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_order_items_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_order_items_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_order_items_import_order_id_fkey"
            columns: ["import_order_id"]
            isOneToOne: false
            referencedRelation: "import_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_order_items_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      import_orders: {
        Row: {
          business_id: string
          closed_at: string | null
          created_at: string
          created_by: string
          currency_code: string
          estimated_arrival_date: string | null
          id: string
          import_number: string
          notes: string | null
          order_date: string
          purchase_type: string
          status: string
          supplier_country: string | null
          supplier_id: string | null
          supplier_order_reference: string | null
          updated_at: string
          working_exchange_rate_to_ils: number | null
        }
        Insert: {
          business_id: string
          closed_at?: string | null
          created_at?: string
          created_by?: string
          currency_code?: string
          estimated_arrival_date?: string | null
          id?: string
          import_number: string
          notes?: string | null
          order_date?: string
          purchase_type?: string
          status?: string
          supplier_country?: string | null
          supplier_id?: string | null
          supplier_order_reference?: string | null
          updated_at?: string
          working_exchange_rate_to_ils?: number | null
        }
        Update: {
          business_id?: string
          closed_at?: string | null
          created_at?: string
          created_by?: string
          currency_code?: string
          estimated_arrival_date?: string | null
          id?: string
          import_number?: string
          notes?: string | null
          order_date?: string
          purchase_type?: string
          status?: string
          supplier_country?: string | null
          supplier_id?: string | null
          supplier_order_reference?: string | null
          updated_at?: string
          working_exchange_rate_to_ils?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "import_orders_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_orders_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_orders_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_orders_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      import_payments: {
        Row: {
          amount: number
          amount_ils: number | null
          business_id: string
          created_at: string
          created_by: string
          currency_code: string
          exchange_rate_to_ils: number | null
          id: string
          import_cost_id: string | null
          import_order_id: string
          notes: string | null
          payee_supplier_id: string | null
          payment_date: string
          payment_status: string
          payment_type: string
          reference: string | null
        }
        Insert: {
          amount: number
          amount_ils?: number | null
          business_id: string
          created_at?: string
          created_by?: string
          currency_code?: string
          exchange_rate_to_ils?: number | null
          id?: string
          import_cost_id?: string | null
          import_order_id: string
          notes?: string | null
          payee_supplier_id?: string | null
          payment_date?: string
          payment_status?: string
          payment_type: string
          reference?: string | null
        }
        Update: {
          amount?: number
          amount_ils?: number | null
          business_id?: string
          created_at?: string
          created_by?: string
          currency_code?: string
          exchange_rate_to_ils?: number | null
          id?: string
          import_cost_id?: string | null
          import_order_id?: string
          notes?: string | null
          payee_supplier_id?: string | null
          payment_date?: string
          payment_status?: string
          payment_type?: string
          reference?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "import_payments_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_payments_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_payments_import_cost_id_fkey"
            columns: ["import_cost_id"]
            isOneToOne: false
            referencedRelation: "import_costs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_payments_import_order_id_fkey"
            columns: ["import_order_id"]
            isOneToOne: false
            referencedRelation: "import_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_payments_payee_supplier_id_fkey"
            columns: ["payee_supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_payments_payee_supplier_id_fkey"
            columns: ["payee_supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      import_pin_sessions: {
        Row: {
          business_id: string
          created_at: string
          expires_at: string
          id: string
          last_activity_at: string
          token: string
          user_id: string
        }
        Insert: {
          business_id: string
          created_at?: string
          expires_at?: string
          id?: string
          last_activity_at?: string
          token?: string
          user_id: string
        }
        Update: {
          business_id?: string
          created_at?: string
          expires_at?: string
          id?: string
          last_activity_at?: string
          token?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "import_pin_sessions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_pin_sessions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      import_pin_settings: {
        Row: {
          business_id: string
          created_at: string
          failed_attempts: number
          last_success_at: string | null
          locked_until: string | null
          pin_hash: string
          updated_at: string
          updated_by: string | null
        }
        Insert: {
          business_id: string
          created_at?: string
          failed_attempts?: number
          last_success_at?: string | null
          locked_until?: string | null
          pin_hash: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          business_id?: string
          created_at?: string
          failed_attempts?: number
          last_success_at?: string | null
          locked_until?: string | null
          pin_hash?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "import_pin_settings_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: true
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_pin_settings_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: true
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      import_receipt_corrections: {
        Row: {
          business_id: string
          created_at: string
          created_by: string
          id: string
          import_order_id: string
          import_receipt_id: string
          import_receipt_item_id: string
          inventory_action_id: string | null
          product_id: string
          quantity_delta: number
          reason: string
        }
        Insert: {
          business_id: string
          created_at?: string
          created_by: string
          id?: string
          import_order_id: string
          import_receipt_id: string
          import_receipt_item_id: string
          inventory_action_id?: string | null
          product_id: string
          quantity_delta: number
          reason: string
        }
        Update: {
          business_id?: string
          created_at?: string
          created_by?: string
          id?: string
          import_order_id?: string
          import_receipt_id?: string
          import_receipt_item_id?: string
          inventory_action_id?: string | null
          product_id?: string
          quantity_delta?: number
          reason?: string
        }
        Relationships: [
          {
            foreignKeyName: "import_receipt_corrections_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_corrections_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_corrections_import_order_id_fkey"
            columns: ["import_order_id"]
            isOneToOne: false
            referencedRelation: "import_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_corrections_import_receipt_id_fkey"
            columns: ["import_receipt_id"]
            isOneToOne: false
            referencedRelation: "import_receipts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_corrections_import_receipt_item_id_fkey"
            columns: ["import_receipt_item_id"]
            isOneToOne: false
            referencedRelation: "import_receipt_items"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_corrections_inventory_action_id_fkey"
            columns: ["inventory_action_id"]
            isOneToOne: true
            referencedRelation: "inventory_actions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_corrections_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      import_receipt_items: {
        Row: {
          applied_at: string | null
          business_id: string
          created_at: string
          id: string
          import_order_item_id: string
          import_receipt_id: string
          inventory_action_id: string | null
          notes: string | null
          product_id: string | null
          received_quantity: number
          updated_at: string
        }
        Insert: {
          applied_at?: string | null
          business_id: string
          created_at?: string
          id?: string
          import_order_item_id: string
          import_receipt_id: string
          inventory_action_id?: string | null
          notes?: string | null
          product_id?: string | null
          received_quantity?: number
          updated_at?: string
        }
        Update: {
          applied_at?: string | null
          business_id?: string
          created_at?: string
          id?: string
          import_order_item_id?: string
          import_receipt_id?: string
          inventory_action_id?: string | null
          notes?: string | null
          product_id?: string | null
          received_quantity?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "import_receipt_items_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_items_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_items_import_order_item_id_fkey"
            columns: ["import_order_item_id"]
            isOneToOne: false
            referencedRelation: "import_order_items"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_items_import_receipt_id_fkey"
            columns: ["import_receipt_id"]
            isOneToOne: false
            referencedRelation: "import_receipts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_items_inventory_action_id_fkey"
            columns: ["inventory_action_id"]
            isOneToOne: true
            referencedRelation: "inventory_actions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipt_items_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      import_receipts: {
        Row: {
          business_id: string
          confirmed_at: string | null
          confirmed_by: string | null
          created_at: string
          created_by: string
          id: string
          import_order_id: string
          notes: string | null
          receipt_number: string
          receiving_date: string
          status: string
          updated_at: string
        }
        Insert: {
          business_id: string
          confirmed_at?: string | null
          confirmed_by?: string | null
          created_at?: string
          created_by: string
          id?: string
          import_order_id: string
          notes?: string | null
          receipt_number: string
          receiving_date?: string
          status?: string
          updated_at?: string
        }
        Update: {
          business_id?: string
          confirmed_at?: string | null
          confirmed_by?: string | null
          created_at?: string
          created_by?: string
          id?: string
          import_order_id?: string
          notes?: string | null
          receipt_number?: string
          receiving_date?: string
          status?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "import_receipts_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipts_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "import_receipts_import_order_id_fkey"
            columns: ["import_order_id"]
            isOneToOne: false
            referencedRelation: "import_orders"
            referencedColumns: ["id"]
          },
        ]
      }
      inventory_actions: {
        Row: {
          action_type: string
          business_id: string
          cost_snapshot_ils: number | null
          currency: string
          discount_ils: number | null
          discount_percent: number | null
          id: string
          is_reversal: boolean
          list_unit_ils: number | null
          notes: string | null
          product_id: string
          purchase_total_ils: number | null
          purchase_unit_ils: number | null
          quantity_after: number | null
          quantity_before: number | null
          quantity_changed: number
          reference_id: string | null
          reference_meta: Json | null
          reference_type: string | null
          reversed_at: string | null
          reversed_by: string | null
          reverses_action_id: string | null
          sale_total_ils: number | null
          sale_unit_ils: number | null
          /**
           * Deployed by salesperson-required-a.additive.sql. Nullable.
           * Do not write it while LEGACY_SALE_ATTRIBUTION_READY is false.
           * Historical rows stay null. Not generated from the live catalog.
           */
          salesperson_employee_id: string | null
          source: string | null
          supplier_id: string | null
          timestamp: string | null
          user_id: string
        }
        Insert: {
          action_type: string
          business_id: string
          cost_snapshot_ils?: number | null
          currency?: string
          discount_ils?: number | null
          discount_percent?: number | null
          id?: string
          is_reversal?: boolean
          list_unit_ils?: number | null
          notes?: string | null
          product_id: string
          purchase_total_ils?: number | null
          purchase_unit_ils?: number | null
          quantity_after?: number | null
          quantity_before?: number | null
          quantity_changed: number
          reference_id?: string | null
          reference_meta?: Json | null
          reference_type?: string | null
          reversed_at?: string | null
          reversed_by?: string | null
          reverses_action_id?: string | null
          sale_total_ils?: number | null
          sale_unit_ils?: number | null
          salesperson_employee_id?: string | null
          source?: string | null
          supplier_id?: string | null
          timestamp?: string | null
          user_id: string
        }
        Update: {
          action_type?: string
          business_id?: string
          cost_snapshot_ils?: number | null
          currency?: string
          discount_ils?: number | null
          discount_percent?: number | null
          id?: string
          is_reversal?: boolean
          list_unit_ils?: number | null
          notes?: string | null
          product_id?: string
          purchase_total_ils?: number | null
          purchase_unit_ils?: number | null
          quantity_after?: number | null
          quantity_before?: number | null
          quantity_changed?: number
          reference_id?: string | null
          reference_meta?: Json | null
          reference_type?: string | null
          reversed_at?: string | null
          reversed_by?: string | null
          reverses_action_id?: string | null
          sale_total_ils?: number | null
          sale_unit_ils?: number | null
          salesperson_employee_id?: string | null
          source?: string | null
          supplier_id?: string | null
          timestamp?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "inventory_actions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "inventory_actions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "inventory_actions_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "inventory_actions_reverses_action_id_fkey"
            columns: ["reverses_action_id"]
            isOneToOne: false
            referencedRelation: "inventory_actions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "inventory_actions_salesperson_employee_fkey"
            columns: ["business_id", "salesperson_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["business_id", "id"]
          },
          {
            foreignKeyName: "inventory_actions_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "inventory_actions_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      sale_lines: {
        Row: {
          axle: string
          business_id: string
          id: string
          inventory_action_id: string
          line_cost_ex_vat_ils: number | null
          line_revenue_gross_ils: number
          line_revenue_net_ils: number
          line_vat_ils: number
          position: number
          product_id: string
          quantity: number
          transaction_id: string
          unit_cost_ils: number | null
          unit_price_gross_ils: number
          list_unit_gross_ils: number | null
          discount_ils: number | null
          discount_percent: number | null
          vat_rate: number
        }
        Insert: {
          axle?: string
          business_id: string
          id?: string
          inventory_action_id: string
          line_cost_ex_vat_ils?: number | null
          line_revenue_gross_ils: number
          line_revenue_net_ils: number
          line_vat_ils: number
          position: number
          product_id: string
          quantity: number
          transaction_id: string
          unit_cost_ils?: number | null
          unit_price_gross_ils: number
          list_unit_gross_ils?: number | null
          discount_ils?: number | null
          discount_percent?: number | null
          vat_rate: number
        }
        Update: {
          axle?: string
          business_id?: string
          id?: string
          inventory_action_id?: string
          line_cost_ex_vat_ils?: number | null
          line_revenue_gross_ils?: number
          line_revenue_net_ils?: number
          line_vat_ils?: number
          position?: number
          product_id?: string
          quantity?: number
          transaction_id?: string
          unit_cost_ils?: number | null
          unit_price_gross_ils?: number
          list_unit_gross_ils?: number | null
          discount_ils?: number | null
          discount_percent?: number | null
          vat_rate?: number
        }
        Relationships: [
          {
            foreignKeyName: "sale_lines_transaction_fkey"
            columns: ["business_id", "transaction_id"]
            isOneToOne: false
            referencedRelation: "sale_transactions"
            referencedColumns: ["business_id", "id"]
          },
          {
            foreignKeyName: "sale_lines_product_fkey"
            columns: ["business_id", "product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["business_id", "id"]
          },
        ]
      }
      sale_transactions: {
        Row: {
          business_id: string
          cost_known_lines: number
          created_by: string
          currency: string
          id: string
          idempotency_key: string
          known_cost_ex_vat_ils: number | null
          line_count: number
          notes: string | null
          revenue_gross_ils: number
          revenue_net_ils: number
          reversed_at: string | null
          reversed_by: string | null
          salesperson_employee_id: string | null
          sold_at: string
          status: string
          units_total: number
          vat_amount_ils: number
          vat_rate: number
        }
        Insert: {
          business_id: string
          cost_known_lines: number
          created_by: string
          currency?: string
          id?: string
          idempotency_key: string
          known_cost_ex_vat_ils?: number | null
          line_count: number
          notes?: string | null
          revenue_gross_ils: number
          revenue_net_ils: number
          reversed_at?: string | null
          reversed_by?: string | null
          salesperson_employee_id?: string | null
          sold_at?: string
          status?: string
          units_total: number
          vat_amount_ils: number
          vat_rate: number
        }
        Update: {
          business_id?: string
          cost_known_lines?: number
          created_by?: string
          currency?: string
          id?: string
          idempotency_key?: string
          known_cost_ex_vat_ils?: number | null
          line_count?: number
          notes?: string | null
          revenue_gross_ils?: number
          revenue_net_ils?: number
          reversed_at?: string | null
          reversed_by?: string | null
          salesperson_employee_id?: string | null
          sold_at?: string
          status?: string
          units_total?: number
          vat_amount_ils?: number
          vat_rate?: number
        }
        Relationships: [
          {
            foreignKeyName: "sale_transactions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "sale_transactions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "sale_transactions_salesperson_fkey"
            columns: ["business_id", "salesperson_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["business_id", "id"]
          },
        ]
      }
      login_attempts: {
        Row: {
          attempted_at: string
          email: string
          id: string
          ip_address: unknown
          success: boolean
          user_agent: string | null
        }
        Insert: {
          attempted_at?: string
          email: string
          id?: string
          ip_address?: unknown
          success?: boolean
          user_agent?: string | null
        }
        Update: {
          attempted_at?: string
          email?: string
          id?: string
          ip_address?: unknown
          success?: boolean
          user_agent?: string | null
        }
        Relationships: []
      }
      notification_settings: {
        Row: {
          business_id: string
          created_at: string
          expiration_days_warning: number
          expiration_enabled: boolean
          id: string
          is_active: boolean
          low_stock_enabled: boolean
          low_stock_enabled_at: string | null
          low_stock_threshold: number
          notification_type: string
          plan_limit_enabled: boolean
          updated_at: string
          whatsapp_to_supplier: boolean
        }
        Insert: {
          business_id: string
          created_at?: string
          expiration_days_warning?: number
          expiration_enabled?: boolean
          id?: string
          is_active?: boolean
          low_stock_enabled?: boolean
          low_stock_enabled_at?: string | null
          low_stock_threshold?: number
          notification_type?: string
          plan_limit_enabled?: boolean
          updated_at?: string
          whatsapp_to_supplier?: boolean
        }
        Update: {
          business_id?: string
          created_at?: string
          expiration_days_warning?: number
          expiration_enabled?: boolean
          id?: string
          is_active?: boolean
          low_stock_enabled?: boolean
          low_stock_enabled_at?: string | null
          low_stock_threshold?: number
          notification_type?: string
          plan_limit_enabled?: boolean
          updated_at?: string
          whatsapp_to_supplier?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "notification_settings_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: true
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_settings_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: true
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      notification_targets: {
        Row: {
          created_at: string
          id: string
          notification_setting_id: string
          updated_at: string
          user_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          notification_setting_id: string
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          id?: string
          notification_setting_id?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "notification_targets_notification_setting_id_fkey"
            columns: ["notification_setting_id"]
            isOneToOne: false
            referencedRelation: "notification_settings"
            referencedColumns: ["id"]
          },
        ]
      }
      notifications: {
        Row: {
          business_id: string
          channel: string
          created_at: string
          id: string
          is_read: boolean
          message: string
          product_id: string | null
          title: string
          type: string
          updated_at: string
          user_id: string
        }
        Insert: {
          business_id: string
          channel?: string
          created_at?: string
          id?: string
          is_read?: boolean
          message: string
          product_id?: string | null
          title: string
          type: string
          updated_at?: string
          user_id: string
        }
        Update: {
          business_id?: string
          channel?: string
          created_at?: string
          id?: string
          is_read?: boolean
          message?: string
          product_id?: string | null
          title?: string
          type?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "notifications_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      payment_sessions: {
        Row: {
          business_id: string
          checkout_url: string | null
          completed_at: string | null
          created_at: string
          expires_at: string | null
          id: string
          is_test: boolean
          metadata: Json
          payment_provider: string
          plan_id: string
          provider_session_id: string | null
          status: string
          user_id: string
        }
        Insert: {
          business_id: string
          checkout_url?: string | null
          completed_at?: string | null
          created_at?: string
          expires_at?: string | null
          id?: string
          is_test?: boolean
          metadata?: Json
          payment_provider: string
          plan_id: string
          provider_session_id?: string | null
          status?: string
          user_id: string
        }
        Update: {
          business_id?: string
          checkout_url?: string | null
          completed_at?: string | null
          created_at?: string
          expires_at?: string | null
          id?: string
          is_test?: boolean
          metadata?: Json
          payment_provider?: string
          plan_id?: string
          provider_session_id?: string | null
          status?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "payment_sessions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_sessions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_sessions_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "subscription_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      permissions: {
        Row: {
          access_scope: string
          created_at: string | null
          description: string | null
          id: string
          role: Database["public"]["Enums"]["user_role"]
        }
        Insert: {
          access_scope: string
          created_at?: string | null
          description?: string | null
          id?: string
          role: Database["public"]["Enums"]["user_role"]
        }
        Update: {
          access_scope?: string
          created_at?: string | null
          description?: string | null
          id?: string
          role?: Database["public"]["Enums"]["user_role"]
        }
        Relationships: []
      }
      procurement_conversations: {
        Row: {
          business_id: string
          created_at: string
          id: string
          last_incoming_at: string | null
          last_outgoing_at: string | null
          mode: string
          procurement_request_id: string
          product_id: string
          status: string
          supplier_id: string
        }
        Insert: {
          business_id: string
          created_at?: string
          id?: string
          last_incoming_at?: string | null
          last_outgoing_at?: string | null
          mode?: string
          procurement_request_id: string
          product_id: string
          status?: string
          supplier_id: string
        }
        Update: {
          business_id?: string
          created_at?: string
          id?: string
          last_incoming_at?: string | null
          last_outgoing_at?: string | null
          mode?: string
          procurement_request_id?: string
          product_id?: string
          status?: string
          supplier_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "procurement_conversations_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_conversations_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_conversations_procurement_request_id_fkey"
            columns: ["procurement_request_id"]
            isOneToOne: false
            referencedRelation: "procurement_requests"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_conversations_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_conversations_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_conversations_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      procurement_messages: {
        Row: {
          conversation_id: string
          created_at: string
          direction: string
          id: string
          message_text: string
          provider_message_id: string | null
          status: string
        }
        Insert: {
          conversation_id: string
          created_at?: string
          direction: string
          id?: string
          message_text: string
          provider_message_id?: string | null
          status?: string
        }
        Update: {
          conversation_id?: string
          created_at?: string
          direction?: string
          id?: string
          message_text?: string
          provider_message_id?: string | null
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "procurement_messages_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "procurement_conversations"
            referencedColumns: ["id"]
          },
        ]
      }
      procurement_requests: {
        Row: {
          approval_status: string
          business_id: string
          created_at: string
          created_by: string | null
          id: string
          notes: string | null
          pair_source: string
          product_id: string
          recommended_quote_id: string | null
          requested_quantity: number
          status: string
          supplier_a_id: string | null
          supplier_b_id: string | null
          trigger_type: string
          updated_at: string
          urgency: string
        }
        Insert: {
          approval_status?: string
          business_id: string
          created_at?: string
          created_by?: string | null
          id?: string
          notes?: string | null
          pair_source?: string
          product_id: string
          recommended_quote_id?: string | null
          requested_quantity?: number
          status?: string
          supplier_a_id?: string | null
          supplier_b_id?: string | null
          trigger_type?: string
          updated_at?: string
          urgency?: string
        }
        Update: {
          approval_status?: string
          business_id?: string
          created_at?: string
          created_by?: string | null
          id?: string
          notes?: string | null
          pair_source?: string
          product_id?: string
          recommended_quote_id?: string | null
          requested_quantity?: number
          status?: string
          supplier_a_id?: string | null
          supplier_b_id?: string | null
          trigger_type?: string
          updated_at?: string
          urgency?: string
        }
        Relationships: [
          {
            foreignKeyName: "procurement_requests_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_requests_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_requests_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_requests_recommended_quote_fkey"
            columns: ["recommended_quote_id"]
            isOneToOne: false
            referencedRelation: "supplier_quotes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_requests_supplier_a_id_fkey"
            columns: ["supplier_a_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_requests_supplier_a_id_fkey"
            columns: ["supplier_a_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_requests_supplier_b_id_fkey"
            columns: ["supplier_b_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_requests_supplier_b_id_fkey"
            columns: ["supplier_b_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      procurement_settings: {
        Row: {
          approval_required: boolean
          business_id: string
          created_at: string
          default_urgency: string
          max_auto_order_amount: number | null
          scoring_weights: Json
          updated_at: string
        }
        Insert: {
          approval_required?: boolean
          business_id: string
          created_at?: string
          default_urgency?: string
          max_auto_order_amount?: number | null
          scoring_weights?: Json
          updated_at?: string
        }
        Update: {
          approval_required?: boolean
          business_id?: string
          created_at?: string
          default_urgency?: string
          max_auto_order_amount?: number | null
          scoring_weights?: Json
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "procurement_settings_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: true
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_settings_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: true
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      procurement_supplier_pairs: {
        Row: {
          business_id: string
          category_id: string | null
          created_at: string
          id: string
          is_active: boolean
          product_id: string | null
          scope: string
          strategy: string
          supplier_a_id: string
          supplier_b_id: string
          updated_at: string
        }
        Insert: {
          business_id: string
          category_id?: string | null
          created_at?: string
          id?: string
          is_active?: boolean
          product_id?: string | null
          scope: string
          strategy?: string
          supplier_a_id: string
          supplier_b_id: string
          updated_at?: string
        }
        Update: {
          business_id?: string
          category_id?: string | null
          created_at?: string
          id?: string
          is_active?: boolean
          product_id?: string | null
          scope?: string
          strategy?: string
          supplier_a_id?: string
          supplier_b_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "procurement_supplier_pairs_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_supplier_pairs_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_supplier_pairs_category_id_fkey"
            columns: ["category_id"]
            isOneToOne: false
            referencedRelation: "categories"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_supplier_pairs_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_supplier_pairs_supplier_a_id_fkey"
            columns: ["supplier_a_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_supplier_pairs_supplier_a_id_fkey"
            columns: ["supplier_a_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_supplier_pairs_supplier_b_id_fkey"
            columns: ["supplier_b_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "procurement_supplier_pairs_supplier_b_id_fkey"
            columns: ["supplier_b_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      product_categories: {
        Row: {
          business_category_id: string
          created_at: string | null
          id: string
          name: string
          updated_at: string | null
        }
        Insert: {
          business_category_id: string
          created_at?: string | null
          id?: string
          name: string
          updated_at?: string | null
        }
        Update: {
          business_category_id?: string
          created_at?: string | null
          id?: string
          name?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "product_categories_business_category_id_fkey"
            columns: ["business_category_id"]
            isOneToOne: false
            referencedRelation: "business_categories"
            referencedColumns: ["id"]
          },
        ]
      }
      product_thresholds: {
        Row: {
          business_id: string
          created_at: string
          id: string
          low_stock_threshold: number
          product_id: string
          updated_at: string
        }
        Insert: {
          business_id: string
          created_at?: string
          id?: string
          low_stock_threshold?: number
          product_id: string
          updated_at?: string
        }
        Update: {
          business_id?: string
          created_at?: string
          id?: string
          low_stock_threshold?: number
          product_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "product_thresholds_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "product_thresholds_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "product_thresholds_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: true
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      products: {
        Row: {
          alert_dismissed: boolean
          archive_reason: string | null
          archived_at: string | null
          archived_by: string | null
          barcode: string | null
          brand_id: string | null
          business_id: string
          cost: number | null
          created_at: string | null
          created_by: string
          enable_whatsapp_supplier_notification: boolean
          expiration_date: string | null
          id: string
          image: string | null
          location: string | null
          name: string
          preferred_supplier_id: string | null
          price: number | null
          product_category_id: string | null
          quantity: number
          supplier_id: string | null
          updated_at: string | null
        }
        Insert: {
          alert_dismissed?: boolean
          archive_reason?: string | null
          archived_at?: string | null
          archived_by?: string | null
          barcode?: string | null
          brand_id?: string | null
          business_id: string
          cost?: number | null
          created_at?: string | null
          created_by: string
          enable_whatsapp_supplier_notification?: boolean
          expiration_date?: string | null
          id?: string
          image?: string | null
          location?: string | null
          name: string
          preferred_supplier_id?: string | null
          price?: number | null
          product_category_id?: string | null
          quantity?: number
          supplier_id?: string | null
          updated_at?: string | null
        }
        Update: {
          alert_dismissed?: boolean
          archive_reason?: string | null
          archived_at?: string | null
          archived_by?: string | null
          barcode?: string | null
          brand_id?: string | null
          business_id?: string
          cost?: number | null
          created_at?: string | null
          created_by?: string
          enable_whatsapp_supplier_notification?: boolean
          expiration_date?: string | null
          id?: string
          image?: string | null
          location?: string | null
          name?: string
          preferred_supplier_id?: string | null
          price?: number | null
          product_category_id?: string | null
          quantity?: number
          supplier_id?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "products_brand_id_fkey"
            columns: ["brand_id"]
            isOneToOne: false
            referencedRelation: "brands"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_preferred_supplier_id_fkey"
            columns: ["preferred_supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_preferred_supplier_id_fkey"
            columns: ["preferred_supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_product_category_id_fkey"
            columns: ["product_category_id"]
            isOneToOne: false
            referencedRelation: "product_categories"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "products_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          avatar_url: string | null
          business_id: string | null
          created_at: string
          display_name: string | null
          first_name: string | null
          id: string
          is_active: boolean
          last_name: string | null
          role: string | null
          updated_at: string
          username: string | null
        }
        Insert: {
          avatar_url?: string | null
          business_id?: string | null
          created_at?: string
          display_name?: string | null
          first_name?: string | null
          id: string
          is_active?: boolean
          last_name?: string | null
          role?: string | null
          updated_at?: string
          username?: string | null
        }
        Update: {
          avatar_url?: string | null
          business_id?: string | null
          created_at?: string
          display_name?: string | null
          first_name?: string | null
          id?: string
          is_active?: boolean
          last_name?: string | null
          role?: string | null
          updated_at?: string
          username?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "profiles_owned_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: true
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_owned_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: true
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      purchase_order_events: {
        Row: {
          business_id: string
          created_at: string
          detail: Json
          employee_id: string | null
          event_type: string
          id: string
          purchase_order_id: string
        }
        Insert: {
          business_id: string
          created_at?: string
          detail?: Json
          employee_id?: string | null
          event_type: string
          id?: string
          purchase_order_id: string
        }
        Update: {
          business_id?: string
          created_at?: string
          detail?: Json
          employee_id?: string | null
          event_type?: string
          id?: string
          purchase_order_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "purchase_order_events_purchase_order_id_fkey"
            columns: ["purchase_order_id"]
            isOneToOne: false
            referencedRelation: "purchase_orders"
            referencedColumns: ["id"]
          },
        ]
      }
      purchase_order_lines: {
        Row: {
          agreed_unit_cost: number | null
          barcode: string | null
          brand: string | null
          business_id: string
          description: string | null
          id: string
          load_index: string | null
          model: string | null
          ordered_qty: number
          product_id: string | null
          purchase_order_id: string
          received_qty: number
          size_label: string | null
          speed_rating: string | null
          supplier_sku: string | null
        }
        Insert: {
          agreed_unit_cost?: number | null
          barcode?: string | null
          brand?: string | null
          business_id: string
          description?: string | null
          id?: string
          load_index?: string | null
          model?: string | null
          ordered_qty: number
          product_id?: string | null
          purchase_order_id: string
          received_qty?: number
          size_label?: string | null
          speed_rating?: string | null
          supplier_sku?: string | null
        }
        Update: {
          agreed_unit_cost?: number | null
          barcode?: string | null
          brand?: string | null
          business_id?: string
          description?: string | null
          id?: string
          load_index?: string | null
          model?: string | null
          ordered_qty?: number
          product_id?: string | null
          purchase_order_id?: string
          received_qty?: number
          size_label?: string | null
          speed_rating?: string | null
          supplier_sku?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "purchase_order_lines_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_order_lines_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_order_lines_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_order_lines_purchase_order_id_fkey"
            columns: ["purchase_order_id"]
            isOneToOne: false
            referencedRelation: "purchase_orders"
            referencedColumns: ["id"]
          },
        ]
      }
      purchase_orders: {
        Row: {
          business_id: string
          close_reason: string | null
          completion: string | null
          confirmed_at: string | null
          confirmed_by: string | null
          created_at: string
          created_by: string
          expected_on: string | null
          id: string
          idempotency_key: string
          last_request_key: string | null
          notes: string | null
          order_number: string | null
          ordered_on: string
          ordering_employee_id: string | null
          status: string
          supplier_id: string | null
          supplier_reference: string | null
          updated_at: string
          version: number
        }
        Insert: {
          business_id: string
          close_reason?: string | null
          completion?: string | null
          confirmed_at?: string | null
          confirmed_by?: string | null
          created_at?: string
          created_by?: string
          expected_on?: string | null
          id?: string
          idempotency_key: string
          last_request_key?: string | null
          notes?: string | null
          order_number?: string | null
          ordered_on?: string
          ordering_employee_id?: string | null
          status?: string
          supplier_id?: string | null
          supplier_reference?: string | null
          updated_at?: string
          version?: number
        }
        Update: {
          business_id?: string
          close_reason?: string | null
          completion?: string | null
          confirmed_at?: string | null
          confirmed_by?: string | null
          created_at?: string
          created_by?: string
          expected_on?: string | null
          id?: string
          idempotency_key?: string
          last_request_key?: string | null
          notes?: string | null
          order_number?: string | null
          ordered_on?: string
          ordering_employee_id?: string | null
          status?: string
          supplier_id?: string | null
          supplier_reference?: string | null
          updated_at?: string
          version?: number
        }
        Relationships: [
          {
            foreignKeyName: "purchase_orders_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_orders_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_orders_ordering_employee_id_fkey"
            columns: ["ordering_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_orders_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_orders_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      purchase_receipt_lines: {
        Row: {
          actual_unit_cost: number | null
          agreed_unit_cost: number | null
          business_id: string
          cost_ack_at: string | null
          cost_ack_employee_id: string | null
          cost_reason: string | null
          id: string
          product_id: string
          purchase_order_line_id: string
          quantity: number
          receipt_id: string
        }
        Insert: {
          actual_unit_cost?: number | null
          agreed_unit_cost?: number | null
          business_id: string
          cost_ack_at?: string | null
          cost_ack_employee_id?: string | null
          cost_reason?: string | null
          id?: string
          product_id: string
          purchase_order_line_id: string
          quantity: number
          receipt_id: string
        }
        Update: {
          actual_unit_cost?: number | null
          agreed_unit_cost?: number | null
          business_id?: string
          cost_ack_at?: string | null
          cost_ack_employee_id?: string | null
          cost_reason?: string | null
          id?: string
          product_id?: string
          purchase_order_line_id?: string
          quantity?: number
          receipt_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "purchase_receipt_lines_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_receipt_lines_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_receipt_lines_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_receipt_lines_purchase_order_line_id_fkey"
            columns: ["purchase_order_line_id"]
            isOneToOne: false
            referencedRelation: "purchase_order_lines"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_receipt_lines_receipt_id_fkey"
            columns: ["receipt_id"]
            isOneToOne: false
            referencedRelation: "purchase_receipts"
            referencedColumns: ["id"]
          },
        ]
      }
      purchase_receipts: {
        Row: {
          business_id: string
          id: string
          idempotency_key: string
          purchase_order_id: string
          received_at: string
          receiving_employee_id: string
        }
        Insert: {
          business_id: string
          id?: string
          idempotency_key: string
          purchase_order_id: string
          received_at?: string
          receiving_employee_id: string
        }
        Update: {
          business_id?: string
          id?: string
          idempotency_key?: string
          purchase_order_id?: string
          received_at?: string
          receiving_employee_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "purchase_receipts_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_receipts_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_receipts_purchase_order_id_fkey"
            columns: ["purchase_order_id"]
            isOneToOne: false
            referencedRelation: "purchase_orders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "purchase_receipts_receiving_employee_id_fkey"
            columns: ["receiving_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["id"]
          },
        ]
      }
      recent_activity: {
        Row: {
          action_type: string
          business_id: string
          created_at: string
          description: string | null
          icon_name: string | null
          id: string
          is_critical: boolean
          is_system_generated: boolean
          metadata: Json | null
          priority_level: string
          product_id: string | null
          quantity_changed: number | null
          status_color: string
          supplier_id: string | null
          timestamp: string
          title: string
          updated_at: string
          user_id: string
        }
        Insert: {
          action_type: string
          business_id: string
          created_at?: string
          description?: string | null
          icon_name?: string | null
          id?: string
          is_critical?: boolean
          is_system_generated?: boolean
          metadata?: Json | null
          priority_level?: string
          product_id?: string | null
          quantity_changed?: number | null
          status_color?: string
          supplier_id?: string | null
          timestamp?: string
          title: string
          updated_at?: string
          user_id: string
        }
        Update: {
          action_type?: string
          business_id?: string
          created_at?: string
          description?: string | null
          icon_name?: string | null
          id?: string
          is_critical?: boolean
          is_system_generated?: boolean
          metadata?: Json | null
          priority_level?: string
          product_id?: string | null
          quantity_changed?: number | null
          status_color?: string
          supplier_id?: string | null
          timestamp?: string
          title?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "recent_activity_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "recent_activity_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "recent_activity_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "recent_activity_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "recent_activity_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      sales_cycles: {
        Row: {
          business_id: string
          created_at: string | null
          id: string
          period_end: string
          period_start: string
          profit: number | null
          total_cost: number | null
          total_revenue: number | null
          updated_at: string | null
        }
        Insert: {
          business_id: string
          created_at?: string | null
          id?: string
          period_end: string
          period_start: string
          profit?: number | null
          total_cost?: number | null
          total_revenue?: number | null
          updated_at?: string | null
        }
        Update: {
          business_id?: string
          created_at?: string | null
          id?: string
          period_end?: string
          period_start?: string
          profit?: number | null
          total_cost?: number | null
          total_revenue?: number | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "sales_cycles_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "sales_cycles_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      stock_alerts: {
        Row: {
          alert_type: string
          business_id: string | null
          created_at: string
          id: string
          product_id: string | null
          product_name: string
          quantity_at_trigger: number
          resolved: boolean | null
          resolved_at: string | null
          supplier_name: string | null
          supplier_phone: string | null
        }
        Insert: {
          alert_type: string
          business_id?: string | null
          created_at?: string
          id?: string
          product_id?: string | null
          product_name: string
          quantity_at_trigger: number
          resolved?: boolean | null
          resolved_at?: string | null
          supplier_name?: string | null
          supplier_phone?: string | null
        }
        Update: {
          alert_type?: string
          business_id?: string | null
          created_at?: string
          id?: string
          product_id?: string | null
          product_name?: string
          quantity_at_trigger?: number
          resolved?: boolean | null
          resolved_at?: string | null
          supplier_name?: string | null
          supplier_phone?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "stock_alerts_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_alerts_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_alerts_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
        ]
      }
      stock_approval_requests: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          created_at: string | null
          id: string
          product_id: string | null
          product_name: string | null
          quantity: number | null
          status: string | null
          supplier_id: string | null
        }
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          created_at?: string | null
          id?: string
          product_id?: string | null
          product_name?: string | null
          quantity?: number | null
          status?: string | null
          supplier_id?: string | null
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          created_at?: string | null
          id?: string
          product_id?: string | null
          product_name?: string | null
          quantity?: number | null
          status?: string | null
          supplier_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "stock_approval_requests_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_approval_requests_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_approval_requests_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_approval_requests_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      stock_approvals: {
        Row: {
          approved_at: string | null
          business_id: string
          created_at: string | null
          id: string
          is_approved: boolean | null
          product_id: string
          product_name: string
        }
        Insert: {
          approved_at?: string | null
          business_id: string
          created_at?: string | null
          id?: string
          is_approved?: boolean | null
          product_id: string
          product_name: string
        }
        Update: {
          approved_at?: string | null
          business_id?: string
          created_at?: string | null
          id?: string
          is_approved?: boolean | null
          product_id?: string
          product_name?: string
        }
        Relationships: []
      }
      subscription_plans: {
        Row: {
          ai_access: boolean | null
          billing_interval: string
          created_at: string | null
          currency: string
          display_order: number | null
          duration_months: number | null
          features: Json | null
          id: string
          is_active: boolean
          is_selectable: boolean
          max_users: number | null
          monthly_price: number | null
          name: string
          payment_provider: string | null
          provider_metadata: Json
          provider_plan_id: string | null
          provider_price_id: string | null
          role: Database["public"]["Enums"]["user_role"]
          setup_fee: number | null
          storage_gb: number | null
          stripe_price_id: string | null
          updated_at: string | null
        }
        Insert: {
          ai_access?: boolean | null
          billing_interval?: string
          created_at?: string | null
          currency?: string
          display_order?: number | null
          duration_months?: number | null
          features?: Json | null
          id?: string
          is_active?: boolean
          is_selectable?: boolean
          max_users?: number | null
          monthly_price?: number | null
          name: string
          payment_provider?: string | null
          provider_metadata?: Json
          provider_plan_id?: string | null
          provider_price_id?: string | null
          role: Database["public"]["Enums"]["user_role"]
          setup_fee?: number | null
          storage_gb?: number | null
          stripe_price_id?: string | null
          updated_at?: string | null
        }
        Update: {
          ai_access?: boolean | null
          billing_interval?: string
          created_at?: string | null
          currency?: string
          display_order?: number | null
          duration_months?: number | null
          features?: Json | null
          id?: string
          is_active?: boolean
          is_selectable?: boolean
          max_users?: number | null
          monthly_price?: number | null
          name?: string
          payment_provider?: string | null
          provider_metadata?: Json
          provider_plan_id?: string | null
          provider_price_id?: string | null
          role?: Database["public"]["Enums"]["user_role"]
          setup_fee?: number | null
          storage_gb?: number | null
          stripe_price_id?: string | null
          updated_at?: string | null
        }
        Relationships: []
      }
      supplier_brands: {
        Row: {
          brand_id: string
          business_id: string
          created_at: string
          id: string
          is_active: boolean
          priority: number
          supplier_id: string
        }
        Insert: {
          brand_id: string
          business_id: string
          created_at?: string
          id?: string
          is_active?: boolean
          priority?: number
          supplier_id: string
        }
        Update: {
          brand_id?: string
          business_id?: string
          created_at?: string
          id?: string
          is_active?: boolean
          priority?: number
          supplier_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "supplier_brands_brand_id_fkey"
            columns: ["brand_id"]
            isOneToOne: false
            referencedRelation: "brands"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_brands_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_brands_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_brands_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_brands_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      supplier_invoices: {
        Row: {
          amount: number
          business_id: string
          created_at: string
          file_url: string | null
          id: string
          invoice_date: string
          supplier_id: string
          updated_at: string
        }
        Insert: {
          amount: number
          business_id: string
          created_at?: string
          file_url?: string | null
          id?: string
          invoice_date: string
          supplier_id: string
          updated_at?: string
        }
        Update: {
          amount?: number
          business_id?: string
          created_at?: string
          file_url?: string | null
          id?: string
          invoice_date?: string
          supplier_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "supplier_invoices_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_invoices_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_invoices_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_invoices_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      supplier_preferences: {
        Row: {
          allow_auto_order: boolean
          business_id: string
          created_at: string
          id: string
          priority_score: number
          supplier_id: string
          updated_at: string
        }
        Insert: {
          allow_auto_order?: boolean
          business_id: string
          created_at?: string
          id?: string
          priority_score?: number
          supplier_id: string
          updated_at?: string
        }
        Update: {
          allow_auto_order?: boolean
          business_id?: string
          created_at?: string
          id?: string
          priority_score?: number
          supplier_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "supplier_preferences_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_preferences_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_preferences_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_preferences_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      supplier_quotes: {
        Row: {
          available: boolean
          created_at: string
          currency: string
          delivery_time_days: number | null
          id: string
          price_per_unit: number
          procurement_request_id: string
          quote_source: string
          raw_message: string | null
          score: number | null
          supplier_id: string
        }
        Insert: {
          available?: boolean
          created_at?: string
          currency?: string
          delivery_time_days?: number | null
          id?: string
          price_per_unit: number
          procurement_request_id: string
          quote_source?: string
          raw_message?: string | null
          score?: number | null
          supplier_id: string
        }
        Update: {
          available?: boolean
          created_at?: string
          currency?: string
          delivery_time_days?: number | null
          id?: string
          price_per_unit?: number
          procurement_request_id?: string
          quote_source?: string
          raw_message?: string | null
          score?: number | null
          supplier_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "supplier_quotes_procurement_request_id_fkey"
            columns: ["procurement_request_id"]
            isOneToOne: false
            referencedRelation: "procurement_requests"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_quotes_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "supplier_quotes_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      suppliers: {
        Row: {
          agent_name: string | null
          business_id: string | null
          contact_email: string | null
          created_at: string | null
          id: string
          name: string
          phone: string | null
          sales_agent_name: string | null
          sales_agent_phone: string | null
          updated_at: string | null
        }
        Insert: {
          agent_name?: string | null
          business_id?: string | null
          contact_email?: string | null
          created_at?: string | null
          id?: string
          name: string
          phone?: string | null
          sales_agent_name?: string | null
          sales_agent_phone?: string | null
          updated_at?: string | null
        }
        Update: {
          agent_name?: string | null
          business_id?: string | null
          contact_email?: string | null
          created_at?: string | null
          id?: string
          name?: string
          phone?: string | null
          sales_agent_name?: string | null
          sales_agent_phone?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "suppliers_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "suppliers_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      user_activity_log: {
        Row: {
          action_type: string
          business_id: string | null
          created_at: string
          entity_id: string | null
          entity_name: string | null
          entity_type: string
          id: string
          ip_address: unknown
          new_values: Json | null
          old_values: Json | null
          timestamp: string
          user_agent: string | null
          user_id: string | null
        }
        Insert: {
          action_type: string
          business_id?: string | null
          created_at?: string
          entity_id?: string | null
          entity_name?: string | null
          entity_type: string
          id?: string
          ip_address?: unknown
          new_values?: Json | null
          old_values?: Json | null
          timestamp?: string
          user_agent?: string | null
          user_id?: string | null
        }
        Update: {
          action_type?: string
          business_id?: string | null
          created_at?: string
          entity_id?: string | null
          entity_name?: string | null
          entity_type?: string
          id?: string
          ip_address?: unknown
          new_values?: Json | null
          old_values?: Json | null
          timestamp?: string
          user_agent?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "user_activity_log_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_activity_log_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      user_businesses: {
        Row: {
          business_id: string
          role: string | null
          user_id: string
        }
        Insert: {
          business_id?: string
          role?: string | null
          user_id?: string
        }
        Update: {
          business_id?: string
          role?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "user_businesses_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_businesses_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      user_roles: {
        Row: {
          business_id: string | null
          created_at: string | null
          id: string
          role: Database["public"]["Enums"]["user_role"]
          updated_at: string | null
          user_id: string
        }
        Insert: {
          business_id?: string | null
          created_at?: string | null
          id?: string
          role?: Database["public"]["Enums"]["user_role"]
          updated_at?: string | null
          user_id: string
        }
        Update: {
          business_id?: string | null
          created_at?: string | null
          id?: string
          role?: Database["public"]["Enums"]["user_role"]
          updated_at?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "user_roles_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_roles_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      user_subscriptions: {
        Row: {
          admin_note: string | null
          business_id: string | null
          canceled_at: string | null
          cancellation_reason: string | null
          created_at: string | null
          current_period_end: string | null
          expires_at: string | null
          id: string
          next_billing_date: string | null
          payment_link_id: string | null
          payment_provider: string | null
          plan_id: string
          provider_customer_id: string | null
          provider_metadata: Json
          provider_payment_id: string | null
          provider_status: string | null
          provider_subscription_id: string | null
          receipt_url: string | null
          started_at: string | null
          status: string | null
          stripe_customer_id: string | null
          stripe_subscription_id: string | null
          subscription_started_at: string | null
          trial_ends_at: string | null
          trial_started_at: string | null
          updated_at: string | null
          user_id: string
        }
        Insert: {
          admin_note?: string | null
          business_id?: string | null
          canceled_at?: string | null
          cancellation_reason?: string | null
          created_at?: string | null
          current_period_end?: string | null
          expires_at?: string | null
          id?: string
          next_billing_date?: string | null
          payment_link_id?: string | null
          payment_provider?: string | null
          plan_id: string
          provider_customer_id?: string | null
          provider_metadata?: Json
          provider_payment_id?: string | null
          provider_status?: string | null
          provider_subscription_id?: string | null
          receipt_url?: string | null
          started_at?: string | null
          status?: string | null
          stripe_customer_id?: string | null
          stripe_subscription_id?: string | null
          subscription_started_at?: string | null
          trial_ends_at?: string | null
          trial_started_at?: string | null
          updated_at?: string | null
          user_id: string
        }
        Update: {
          admin_note?: string | null
          business_id?: string | null
          canceled_at?: string | null
          cancellation_reason?: string | null
          created_at?: string | null
          current_period_end?: string | null
          expires_at?: string | null
          id?: string
          next_billing_date?: string | null
          payment_link_id?: string | null
          payment_provider?: string | null
          plan_id?: string
          provider_customer_id?: string | null
          provider_metadata?: Json
          provider_payment_id?: string | null
          provider_status?: string | null
          provider_subscription_id?: string | null
          receipt_url?: string | null
          started_at?: string | null
          status?: string | null
          stripe_customer_id?: string | null
          stripe_subscription_id?: string | null
          subscription_started_at?: string | null
          trial_ends_at?: string | null
          trial_started_at?: string | null
          updated_at?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "user_subscriptions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_subscriptions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_subscriptions_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "subscription_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      whatsapp_notifications_log: {
        Row: {
          business_id: string
          created_at: string
          id: string
          message_text: string
          product_id: string
          recipient_phone: string
          sales_agent_phone: string
          sent_at: string | null
          supplier_id: string
          trigger_type: string | null
          updated_at: string
          was_sent: boolean
        }
        Insert: {
          business_id: string
          created_at?: string
          id?: string
          message_text: string
          product_id: string
          recipient_phone: string
          sales_agent_phone: string
          sent_at?: string | null
          supplier_id: string
          trigger_type?: string | null
          updated_at?: string
          was_sent?: boolean
        }
        Update: {
          business_id?: string
          created_at?: string
          id?: string
          message_text?: string
          product_id?: string
          recipient_phone?: string
          sales_agent_phone?: string
          sent_at?: string | null
          supplier_id?: string
          trigger_type?: string | null
          updated_at?: string
          was_sent?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "whatsapp_notifications_log_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "whatsapp_notifications_log_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "whatsapp_notifications_log_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "whatsapp_notifications_log_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "whatsapp_notifications_log_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      brand_aliases: {
        Row: { id: string; brand_id: string; alias_name: string; normalized_alias: string; created_at: string }
        Insert: { id?: string; brand_id: string; alias_name: string; created_at?: string }
        Update: { alias_name?: string }
        Relationships: []
      }
      tire_models: {
        Row: { id: string; brand_id: string; model_name: string; normalized_name: string; created_at: string; updated_at: string }
        Insert: { id?: string; brand_id: string; model_name: string; created_at?: string; updated_at?: string }
        Update: { model_name?: string }
        Relationships: []
      }
      tire_model_aliases: {
        Row: { id: string; tire_model_id: string; brand_id: string; alias_name: string; normalized_alias: string; created_at: string }
        Insert: { id?: string; tire_model_id: string; brand_id: string; alias_name: string; created_at?: string }
        Update: { alias_name?: string }
        Relationships: []
      }
      product_tire_specs: {
        Row: {
          product_id: string
          business_id: string
          model_name: string | null
          width_mm: number | null
          aspect_ratio: number | null
          rim_inch: number | null
          load_index: number | null
          speed_rating: string | null
          extra_marks: string[] | null
          manufacturer_marking: string | null
          internal_sku: string | null
          manufacturer_sku: string | null
          created_at: string
          load_index_secondary: number | null
          updated_at: string
          verified_at: string | null
          verified_by: string | null
          tire_model_id: string | null
          construction: string | null
          extra_load: boolean | null
          run_flat: boolean | null
          acoustic_foam: boolean | null
          oem_homologation: string | null
          wet_grip_class: string | null
          fuel_efficiency_class: string | null
          external_noise_db: number | null
          external_noise_class: string | null
          utqg_traction: string | null
          utqg_temperature: string | null
          utqg_treadwear: number | null
          eu_label_applicability: string
          utqg_applicability: string
          eu_label_evidence: string | null
          utqg_sidewall_evidence: string | null
          performance_verification_state: string
          performance_verification_provenance: string | null
          performance_verified_by: string | null
          performance_verified_at: string | null
          verification_state: string
          verification_provenance: string | null
        }
        Insert: {
          product_id: string
          business_id: string
          model_name?: string | null
          width_mm?: number | null
          aspect_ratio?: number | null
          rim_inch?: number | null
          load_index?: number | null
          speed_rating?: string | null
          extra_marks?: string[] | null
          manufacturer_marking?: string | null
          internal_sku?: string | null
          manufacturer_sku?: string | null
          load_index_secondary?: number | null
          tire_model_id?: string | null
          construction?: string | null
          extra_load?: boolean | null
          run_flat?: boolean | null
          acoustic_foam?: boolean | null
          oem_homologation?: string | null
          wet_grip_class?: string | null
          fuel_efficiency_class?: string | null
          external_noise_db?: number | null
          external_noise_class?: string | null
          utqg_traction?: string | null
          utqg_temperature?: string | null
          utqg_treadwear?: number | null
          eu_label_applicability?: string
          utqg_applicability?: string
          eu_label_evidence?: string | null
          utqg_sidewall_evidence?: string | null
          performance_verification_state?: string
          verification_state?: string
        }
        Update: {
          model_name?: string | null
          width_mm?: number | null
          aspect_ratio?: number | null
          rim_inch?: number | null
          load_index?: number | null
          speed_rating?: string | null
          extra_marks?: string[] | null
          manufacturer_marking?: string | null
          internal_sku?: string | null
          manufacturer_sku?: string | null
          load_index_secondary?: number | null
          tire_model_id?: string | null
          construction?: string | null
          extra_load?: boolean | null
          run_flat?: boolean | null
          acoustic_foam?: boolean | null
          oem_homologation?: string | null
          wet_grip_class?: string | null
          fuel_efficiency_class?: string | null
          external_noise_db?: number | null
          external_noise_class?: string | null
          utqg_traction?: string | null
          utqg_temperature?: string | null
          utqg_treadwear?: number | null
          eu_label_applicability?: string
          utqg_applicability?: string
          eu_label_evidence?: string | null
          utqg_sidewall_evidence?: string | null
          performance_verification_state?: string
          verification_state?: string
        }
        Relationships: []
      }
      product_tire_spec_events: {
        Row: {
          id: string
          product_id: string
          business_id: string
          action: string
          actor_id: string | null
          previous_brand_id: string | null
          new_brand_id: string | null
          created_at: string
        }
        Insert: {
          id?: string
          product_id: string
          business_id: string
          action: string
          actor_id?: string | null
          previous_brand_id?: string | null
          new_brand_id?: string | null
          created_at?: string
        }
        Update: { action?: string }
        Relationships: []
      }
    }
    Views: {
      audit_logs_safe: {
        Row: {
          action_type: string | null
          business_id: string | null
          created_at: string | null
          details: Json | null
          id: string | null
          ip_address: unknown
          target_id: string | null
          target_type: string | null
          timestamp: string | null
          user_agent: string | null
          user_id: string | null
        }
        Insert: {
          action_type?: string | null
          business_id?: string | null
          created_at?: string | null
          details?: never
          id?: string | null
          ip_address?: never
          target_id?: string | null
          target_type?: string | null
          timestamp?: string | null
          user_agent?: never
          user_id?: string | null
        }
        Update: {
          action_type?: string | null
          business_id?: string | null
          created_at?: string | null
          details?: never
          id?: string | null
          ip_address?: never
          target_id?: string | null
          target_type?: string | null
          timestamp?: string | null
          user_agent?: never
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "audit_logs_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "audit_logs_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      billing_events_live: {
        Row: {
          business_id: string | null
          created_at: string | null
          event_type: string | null
          id: string | null
          metadata: Json | null
          new_status: string | null
          old_status: string | null
          source: string | null
          user_id: string | null
        }
        Insert: {
          business_id?: string | null
          created_at?: string | null
          event_type?: string | null
          id?: string | null
          metadata?: Json | null
          new_status?: string | null
          old_status?: string | null
          source?: string | null
          user_id?: string | null
        }
        Update: {
          business_id?: string | null
          created_at?: string | null
          event_type?: string | null
          id?: string | null
          metadata?: Json | null
          new_status?: string | null
          old_status?: string | null
          source?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "billing_events_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "billing_events_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      businesses_safe: {
        Row: {
          address: string | null
          business_category_id: string | null
          business_type: string | null
          created_at: string | null
          employee_count: number | null
          id: string | null
          industry: string | null
          name: string | null
          official_email: string | null
          owner_id: string | null
          phone: string | null
          plan_id: string | null
          updated_at: string | null
        }
        Insert: {
          address?: string | null
          business_category_id?: string | null
          business_type?: string | null
          created_at?: string | null
          employee_count?: number | null
          id?: string | null
          industry?: string | null
          name?: string | null
          official_email?: string | null
          owner_id?: string | null
          phone?: string | null
          plan_id?: string | null
          updated_at?: string | null
        }
        Update: {
          address?: string | null
          business_category_id?: string | null
          business_type?: string | null
          created_at?: string | null
          employee_count?: number | null
          id?: string | null
          industry?: string | null
          name?: string | null
          official_email?: string | null
          owner_id?: string | null
          phone?: string | null
          plan_id?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "businesses_business_category_id_fkey"
            columns: ["business_category_id"]
            isOneToOne: false
            referencedRelation: "business_categories"
            referencedColumns: ["id"]
          },
        ]
      }
      payment_sessions_live: {
        Row: {
          business_id: string | null
          checkout_url: string | null
          completed_at: string | null
          created_at: string | null
          expires_at: string | null
          id: string | null
          is_test: boolean | null
          metadata: Json | null
          payment_provider: string | null
          plan_id: string | null
          provider_session_id: string | null
          status: string | null
          user_id: string | null
        }
        Insert: {
          business_id?: string | null
          checkout_url?: string | null
          completed_at?: string | null
          created_at?: string | null
          expires_at?: string | null
          id?: string | null
          is_test?: boolean | null
          metadata?: Json | null
          payment_provider?: string | null
          plan_id?: string | null
          provider_session_id?: string | null
          status?: string | null
          user_id?: string | null
        }
        Update: {
          business_id?: string | null
          checkout_url?: string | null
          completed_at?: string | null
          created_at?: string | null
          expires_at?: string | null
          id?: string | null
          is_test?: boolean | null
          metadata?: Json | null
          payment_provider?: string | null
          plan_id?: string | null
          provider_session_id?: string | null
          status?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "payment_sessions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_sessions_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_sessions_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "subscription_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      suppliers_safe: {
        Row: {
          agent_name: string | null
          business_id: string | null
          contact_email: string | null
          created_at: string | null
          id: string | null
          name: string | null
          phone: string | null
          sales_agent_name: string | null
          sales_agent_phone: string | null
          updated_at: string | null
        }
        Insert: {
          agent_name?: string | null
          business_id?: string | null
          contact_email?: never
          created_at?: string | null
          id?: string | null
          name?: string | null
          phone?: never
          sales_agent_name?: string | null
          sales_agent_phone?: never
          updated_at?: string | null
        }
        Update: {
          agent_name?: string | null
          business_id?: string | null
          contact_email?: never
          created_at?: string | null
          id?: string | null
          name?: string | null
          phone?: never
          sales_agent_name?: string | null
          sales_agent_phone?: never
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "suppliers_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "suppliers_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      user_activity_log_safe: {
        Row: {
          action_type: string | null
          business_id: string | null
          created_at: string | null
          entity_id: string | null
          entity_name: string | null
          entity_type: string | null
          id: string | null
          ip_address: unknown
          new_values: Json | null
          old_values: Json | null
          timestamp: string | null
          user_agent: string | null
          user_id: string | null
        }
        Insert: {
          action_type?: string | null
          business_id?: string | null
          created_at?: string | null
          entity_id?: string | null
          entity_name?: string | null
          entity_type?: string | null
          id?: string | null
          ip_address?: never
          new_values?: never
          old_values?: never
          timestamp?: string | null
          user_agent?: never
          user_id?: string | null
        }
        Update: {
          action_type?: string | null
          business_id?: string | null
          created_at?: string | null
          entity_id?: string | null
          entity_name?: string | null
          entity_type?: string | null
          id?: string | null
          ip_address?: never
          new_values?: never
          old_values?: never
          timestamp?: string | null
          user_agent?: never
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "user_activity_log_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_activity_log_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      whatsapp_notifications_log_safe: {
        Row: {
          business_id: string | null
          created_at: string | null
          id: string | null
          message_text: string | null
          product_id: string | null
          recipient_phone: string | null
          sales_agent_phone: string | null
          sent_at: string | null
          supplier_id: string | null
          trigger_type: string | null
          updated_at: string | null
          was_sent: boolean | null
        }
        Insert: {
          business_id?: string | null
          created_at?: string | null
          id?: string | null
          message_text?: never
          product_id?: string | null
          recipient_phone?: never
          sales_agent_phone?: never
          sent_at?: string | null
          supplier_id?: string | null
          trigger_type?: string | null
          updated_at?: string | null
          was_sent?: boolean | null
        }
        Update: {
          business_id?: string | null
          created_at?: string | null
          id?: string | null
          message_text?: never
          product_id?: string | null
          recipient_phone?: never
          sales_agent_phone?: never
          sent_at?: string | null
          supplier_id?: string | null
          trigger_type?: string | null
          updated_at?: string | null
          was_sent?: boolean | null
        }
        Relationships: [
          {
            foreignKeyName: "whatsapp_notifications_log_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "whatsapp_notifications_log_business_id_fkey"
            columns: ["business_id"]
            isOneToOne: false
            referencedRelation: "businesses_safe"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "whatsapp_notifications_log_product_id_fkey"
            columns: ["product_id"]
            isOneToOne: false
            referencedRelation: "products"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "whatsapp_notifications_log_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "whatsapp_notifications_log_supplier_id_fkey"
            columns: ["supplier_id"]
            isOneToOne: false
            referencedRelation: "suppliers_safe"
            referencedColumns: ["id"]
          },
        ]
      }
      // Deployed. The client reads these tables only while PURCHASE_ORDERS_READY is true.
      // Row types cover the columns the ledger screen selects.
      purchase_orders: {
        Row: {
          business_id: string
          expected_on: string | null
          id: string
          notes: string | null
          order_number: string | null
          ordered_on: string
          ordering_employee_id: string | null
          status: string
          supplier_id: string | null
          supplier_reference: string | null
          version: number
        }
        Insert: {
          business_id: string
          expected_on?: string | null
          id?: string
          notes?: string | null
          order_number?: string | null
          ordered_on?: string
          ordering_employee_id?: string | null
          status?: string
          supplier_id?: string | null
          supplier_reference?: string | null
          version?: number
        }
        Update: {
          business_id?: string
          expected_on?: string | null
          notes?: string | null
          order_number?: string | null
          ordered_on?: string
          ordering_employee_id?: string | null
          status?: string
          supplier_id?: string | null
          supplier_reference?: string | null
          version?: number
        }
        Relationships: []
      }
      purchase_order_lines: {
        Row: {
          agreed_unit_cost: number | null
          barcode: string | null
          brand: string | null
          description: string | null
          id: string
          load_index: string | null
          model: string | null
          ordered_qty: number
          product_id: string | null
          purchase_order_id: string
          received_qty: number
          size_label: string | null
          speed_rating: string | null
          supplier_sku: string | null
        }
        Insert: {
          agreed_unit_cost?: number | null
          barcode?: string | null
          brand?: string | null
          description?: string | null
          id?: string
          load_index?: string | null
          model?: string | null
          ordered_qty: number
          product_id?: string | null
          purchase_order_id: string
          received_qty?: number
          size_label?: string | null
          speed_rating?: string | null
          supplier_sku?: string | null
        }
        Update: {
          agreed_unit_cost?: number | null
          barcode?: string | null
          brand?: string | null
          description?: string | null
          ordered_qty?: number
          product_id?: string | null
          received_qty?: number
          size_label?: string | null
          speed_rating?: string | null
          supplier_sku?: string | null
        }
        Relationships: []
      }
      catalog_products_missing_performance: {
        Row: { business_id: string; product_id: string }
        Relationships: []
      }
    }
    Functions: {
      archive_product: {
        Args: { p_product_id: string; p_reason?: string }
        Returns: Json
      }
      reactivate_product: {
        Args: { p_product_id: string; p_reason?: string }
        Returns: Json
      }
      bi_analytics_yearly: {
        Args: { p_business_id: string; p_year: number }
        Returns: Json
      }
      business_billing_status: {
        Args: { p_business_id: string }
        Returns: string
      }
      bytea_to_text: { Args: { data: string }; Returns: string }
      can_access_business_analytics: {
        Args: { _business_id: string; _user_id?: string }
        Returns: boolean
      }
      can_business_write: { Args: { p_business_id: string }; Returns: boolean }
      can_verify_product_tire_spec: { Args: { p_business_id: string }; Returns: boolean }
      manager_save_product_editor: {
        Args: {
          p_business_id: string
          p_product_id: string
          p_product?: Json
          p_expected_brand_id?: string | null
          p_spec?: Json | null
          p_expected_spec_updated_at?: string | null
          p_low_stock_threshold?: number | null
          p_technical_verification?: string | null
          p_performance_verification?: string | null
        }
        Returns: Json
      }
      catalog_set_product_manufacturer: {
        Args: { p_business_id: string; p_product_id: string; p_brand_id: string | null }
        Returns: undefined
      }
      catalog_set_product_manufacturer_at: {
        Args: { p_business_id: string; p_product_id: string; p_brand_id: string | null; p_expected_brand_id: string | null }
        Returns: undefined
      }
      confirm_product_tire_performance: {
        Args: {
          p_business_id: string
          p_product_id: string
          p_wet_grip_class: string | null
          p_fuel_efficiency_class: string | null
          p_external_noise_db: number | null
          p_external_noise_class: string | null
          p_eu_label_applicability: string
          p_eu_label_evidence: string | null
          p_utqg_traction: string | null
          p_utqg_temperature: string | null
          p_utqg_treadwear: number | null
          p_utqg_applicability: string
          p_utqg_sidewall_evidence: string | null
          p_performance_verification_state: string
        }
        Returns: undefined
      }
      confirm_product_tire_performance_at: {
        Args: {
          p_business_id: string
          p_product_id: string
          p_wet_grip_class: string | null
          p_fuel_efficiency_class: string | null
          p_external_noise_db: number | null
          p_external_noise_class: string | null
          p_eu_label_applicability: string
          p_eu_label_evidence: string | null
          p_utqg_traction: string | null
          p_utqg_temperature: string | null
          p_utqg_treadwear: number | null
          p_utqg_applicability: string
          p_utqg_sidewall_evidence: string | null
          p_performance_verification_state: string
          p_expected_updated_at: string
        }
        Returns: undefined
      }
      confirm_product_tire_specification: {
        Args: {
          p_business_id: string
          p_product_id: string
          p_tire_model_id: string | null
          p_width_mm: number | null
          p_aspect_ratio: number | null
          p_rim_inch: number | null
          p_construction: string | null
          p_load_index: number | null
          p_speed_rating: string | null
          p_extra_load: boolean | null
          p_run_flat: boolean | null
          p_acoustic_foam: boolean | null
          p_oem_homologation: string | null
          p_verification_state: string
        }
        Returns: undefined
      }
      confirm_product_tire_specification_at: {
        Args: {
          p_business_id: string
          p_product_id: string
          p_tire_model_id: string | null
          p_width_mm: number | null
          p_aspect_ratio: number | null
          p_rim_inch: number | null
          p_construction: string | null
          p_load_index: number | null
          p_speed_rating: string | null
          p_extra_load: boolean | null
          p_run_flat: boolean | null
          p_acoustic_foam: boolean | null
          p_oem_homologation: string | null
          p_verification_state: string
          p_expected_updated_at: string
        }
        Returns: undefined
      }
      register_tire_model: {
        Args: { p_business_id: string; p_brand_id: string; p_name: string }
        Returns: string
      }
      register_catalog_manufacturer: {
        Args: { p_business_id: string; p_name: string; p_aliases?: string[] }
        Returns: Json
      }
      register_catalog_tire_model: {
        Args: { p_business_id: string; p_brand_id: string; p_name: string; p_aliases?: string[] }
        Returns: Json
      }
      resolve_manufacturer: { Args: { p_name: string }; Returns: string }
      can_manage_business_imports: {
        Args: { _business_id: string; _user_id?: string }
        Returns: boolean
      }
      can_view_business_financials: {
        Args: { business_uuid: string }
        Returns: boolean
      }
      check_expiration_notifications: { Args: never; Returns: undefined }
      check_low_stock_notifications: { Args: never; Returns: undefined }
      check_rate_limit: {
        Args: {
          max_attempts?: number
          time_window_minutes?: number
          user_email: string
          user_ip?: unknown
        }
        Returns: boolean
      }
      cleanup_old_audit_logs: { Args: never; Returns: undefined }
      complete_business_onboarding: {
        Args: { p_business_id: string }
        Returns: boolean
      }
      complete_quick_sale: {
        Args: {
          p_business_id: string
          p_idempotency_key: string
          p_lines: Json
          p_notes: string | null
          p_salesperson_employee_id: string | null
        }
        Returns: Json
      }
      create_brand_if_missing: {
        Args: { p_business_id: string; p_name: string; p_tier?: string }
        Returns: string
      }
      create_business_for_new_user: {
        Args: { p_business_name: string; p_phone?: string }
        Returns: string
      }
      delete_test_payment_session: {
        Args: { p_session_id: string }
        Returns: undefined
      }
      delete_user_by_admin: {
        Args: { target_user_id: string }
        Returns: boolean
      }
      ensure_trial_subscription: { Args: never; Returns: undefined }
      execute_inventory_transaction: {
        Args: {
          p_action_type: string
          p_business_id: string
          p_cost_snapshot_ils?: number
          p_discount_ils?: number
          p_discount_percent?: number
          p_list_unit_ils?: number
          p_notes?: string
          p_product_id: string
          p_purchase_total_ils?: number
          p_purchase_unit_ils?: number
          p_quantity_changed: number
          p_reference_id?: string
          p_reference_meta?: Json
          p_reference_type?: string
          p_sale_total_ils?: number
          p_sale_unit_ils?: number
          p_source?: string
          p_supplier_id?: string
          p_user_id: string
        }
        Returns: Json
      }
      generate_weekly_stock_summary: {
        Args: { target_business_id: string }
        Returns: Json
      }
      get_expiring_products: {
        Args: { days_ahead?: number; target_business_id?: string }
        Returns: {
          business_id: string
          days_until_expiry: number
          expiration_date: string
          product_id: string
          product_name: string
          quantity: number
          supplier_name: string
        }[]
      }
      get_last_sale_at_by_product: {
        Args: { p_business_id: string }
        Returns: {
          last_sale_at: string
          product_id: string
        }[]
      }
      get_product_autocomplete: {
        Args: {
          business_uuid?: string
          limit_count?: number
          search_term: string
        }
        Returns: {
          product_count: number
          suggestion: string
        }[]
      }
      get_top_sales_by_dimension: {
        Args: {
          p_business_id: string
          p_date_from: string
          p_date_to: string
          p_dimension?: string
          p_limit?: number
        }
        Returns: Json
      }
      get_user_business_context: {
        Args: { user_uuid?: string }
        Returns: {
          business_id: string
          business_name: string
          is_owner: boolean
          user_role: string
        }[]
      }
      get_user_profile_for_admin: {
        Args: { target_user_id: string }
        Returns: {
          business_name: string
          created_at: string
          email: string
          first_name: string
          is_active: boolean
          last_name: string
          role: Database["public"]["Enums"]["user_role"]
          subscription_plan: string
          subscription_status: string
          user_id: string
        }[]
      }
      get_user_role: {
        Args: { user_uuid?: string }
        Returns: Database["public"]["Enums"]["user_role"]
      }
      get_users_for_admin_search: {
        Args: { search_pattern: string }
        Returns: {
          created_at: string
          email: string
          first_name: string
          last_name: string
          role: Database["public"]["Enums"]["user_role"]
          user_id: string
        }[]
      }
      has_role_or_higher: {
        Args: {
          required_role: Database["public"]["Enums"]["user_role"]
          user_uuid?: string
        }
        Returns: boolean
      }
      http: {
        Args: { request: Database["public"]["CompositeTypes"]["http_request"] }
        Returns: Database["public"]["CompositeTypes"]["http_response"]
        SetofOptions: {
          from: "http_request"
          to: "http_response"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      http_delete:
        | {
            Args: { uri: string }
            Returns: Database["public"]["CompositeTypes"]["http_response"]
            SetofOptions: {
              from: "*"
              to: "http_response"
              isOneToOne: true
              isSetofReturn: false
            }
          }
        | {
            Args: { content: string; content_type: string; uri: string }
            Returns: Database["public"]["CompositeTypes"]["http_response"]
            SetofOptions: {
              from: "*"
              to: "http_response"
              isOneToOne: true
              isSetofReturn: false
            }
          }
      http_get:
        | {
            Args: { uri: string }
            Returns: Database["public"]["CompositeTypes"]["http_response"]
            SetofOptions: {
              from: "*"
              to: "http_response"
              isOneToOne: true
              isSetofReturn: false
            }
          }
        | {
            Args: { data: Json; uri: string }
            Returns: Database["public"]["CompositeTypes"]["http_response"]
            SetofOptions: {
              from: "*"
              to: "http_response"
              isOneToOne: true
              isSetofReturn: false
            }
          }
      http_head: {
        Args: { uri: string }
        Returns: Database["public"]["CompositeTypes"]["http_response"]
        SetofOptions: {
          from: "*"
          to: "http_response"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      http_header: {
        Args: { field: string; value: string }
        Returns: Database["public"]["CompositeTypes"]["http_header"]
        SetofOptions: {
          from: "*"
          to: "http_header"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      http_list_curlopt: {
        Args: never
        Returns: {
          curlopt: string
          value: string
        }[]
      }
      http_patch: {
        Args: { content: string; content_type: string; uri: string }
        Returns: Database["public"]["CompositeTypes"]["http_response"]
        SetofOptions: {
          from: "*"
          to: "http_response"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      http_post:
        | {
            Args: { content: string; content_type: string; uri: string }
            Returns: Database["public"]["CompositeTypes"]["http_response"]
            SetofOptions: {
              from: "*"
              to: "http_response"
              isOneToOne: true
              isSetofReturn: false
            }
          }
        | {
            Args: { data: Json; uri: string }
            Returns: Database["public"]["CompositeTypes"]["http_response"]
            SetofOptions: {
              from: "*"
              to: "http_response"
              isOneToOne: true
              isSetofReturn: false
            }
          }
      http_put: {
        Args: { content: string; content_type: string; uri: string }
        Returns: Database["public"]["CompositeTypes"]["http_response"]
        SetofOptions: {
          from: "*"
          to: "http_response"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      http_reset_curlopt: { Args: never; Returns: boolean }
      http_set_curlopt: {
        Args: { curlopt: string; value: string }
        Returns: boolean
      }
      import_closure_readiness: {
        Args: { p_import_order_id: string }
        Returns: Json
      }
      import_item_resolve_shortage: {
        Args: {
          p_item_id: string
          p_notes?: string
          p_quantity?: number
          p_resolution: string
        }
        Returns: Json
      }
      import_order_close: {
        Args: {
          p_import_order_id: string
          p_pin_token?: string
          p_price_updates?: Json
        }
        Returns: Json
      }
      import_order_cost_summary: {
        Args: { p_import_order_id: string }
        Returns: {
          effective_total_ils: number
          estimated_total_ils: number
          final_total_ils: number
          finalized_lines: number
          lines: number
          variance_ils: number
          variance_percent: number
        }[]
      }
      import_order_delete: {
        Args: { p_order_id: string; p_pin: string }
        Returns: boolean
      }
      import_order_landed_cost: {
        Args: { p_import_order_id: string }
        Returns: {
          expected_gross_margin_percent: number
          expected_gross_profit_per_unit_ils: number
          expected_landed_unit_cost_ils: number
          item_id: string
          ordered_quantity: number
          overhead_per_unit_ils: number
          planned_sale_price_ils: number
          product_description: string
          product_id: string
          received_quantity: number
          unit_purchase_cost_ils: number
        }[]
      }
      import_order_summary: {
        Args: { p_import_order_id: string }
        Returns: Json
      }
      import_orders_page: {
        Args: {
          p_business_id: string
          p_limit?: number
          p_offset?: number
          p_scope?: string
          p_search?: string
          p_status?: string
        }
        Returns: {
          currency_code: string
          estimated_arrival_date: string
          estimated_total_cost_ils: number
          goods_cost_ils: number
          id: string
          import_costs_ils: number
          import_number: string
          order_date: string
          ordered_units: number
          paid_ils: number
          purchase_type: string
          received_units: number
          remaining_payment_ils: number
          status: string
          supplier_id: string
          supplier_name: string
          total_count: number
        }[]
      }
      import_pin_lock: {
        Args: { p_business_id: string; p_token?: string }
        Returns: boolean
      }
      import_pin_session_touch: {
        Args: { p_business_id: string; p_token: string }
        Returns: {
          expires_at: string
          valid: boolean
        }[]
      }
      import_pin_set: {
        Args: {
          p_business_id: string
          p_current_pin?: string
          p_new_pin: string
        }
        Returns: boolean
      }
      import_pin_status: {
        Args: { p_business_id: string }
        Returns: {
          failed_attempts: number
          is_configured: boolean
          is_locked: boolean
          locked_until: string
        }[]
      }
      import_pin_verify: {
        Args: { p_business_id: string; p_pin: string }
        Returns: {
          attempts_left: number
          expires_at: string
          locked_until: string
          success: boolean
          token: string
        }[]
      }
      import_quantity_in_transit: {
        Args: { p_business_id: string; p_product_ids: string[] }
        Returns: {
          product_id: string
          quantity_in_transit: number
        }[]
      }
      import_receipt_cancel_draft: {
        Args: { p_receipt_id: string }
        Returns: undefined
      }
      import_receipt_confirm: { Args: { p_receipt_id: string }; Returns: Json }
      import_receipt_correct: {
        Args: {
          p_quantity_delta: number
          p_reason: string
          p_receipt_item_id: string
        }
        Returns: Json
      }
      import_receipt_save_draft: {
        Args: { p_lines: Json; p_receipt_id: string }
        Returns: Json
      }
      import_receipt_start: {
        Args: { p_import_order_id: string }
        Returns: string
      }
      insights_aggregate: {
        Args: {
          p_business_id: string
          p_cost_increase_percent?: number
          p_dead_stock_days?: number
          p_high_discount_percent?: number
          p_lookback_purchases_days?: number
          p_lookback_sales_days?: number
          p_low_margin_percent?: number
          p_stockout_days_cover?: number
        }
        Returns: Json
      }
      inventory_products_page:
        | {
            Args: {
              p_business_id: string
              p_limit?: number
              p_offset?: number
              p_search?: string
              p_stock_filter?: string
            }
            Returns: Json
          }
        | {
            Args: {
              p_business_id: string
              p_limit: number
              p_offset: number
              p_search: string
              p_search_terms: string[]
              p_stock_filter: string
            }
            Returns: Json
          }
      inventory_stock_counts: { Args: { p_business_id: string }; Returns: Json }
      is_active_business_actor: {
        Args: { _business_id: string; _user_id?: string }
        Returns: boolean
      }
      is_business_member: {
        Args: { _business_id: string; _user_id?: string }
        Returns: boolean
      }
      is_business_name_available: {
        Args: { business_name: string }
        Returns: boolean
      }
      is_first_user_in_business: {
        Args: { business_uuid: string }
        Returns: boolean
      }
      log_audit_event: {
        Args: {
          p_action_type: string
          p_business_id?: string
          p_details?: Json
          p_ip_address?: unknown
          p_target_id?: string
          p_target_type?: string
          p_user_agent?: string
        }
        Returns: string
      }
      log_login_attempt: {
        Args: {
          is_success?: boolean
          user_agent_string?: string
          user_email: string
          user_ip?: unknown
        }
        Returns: undefined
      }
      log_user_activity: {
        Args: {
          p_action_type: string
          p_business_id: string
          p_entity_id: string
          p_entity_name: string
          p_entity_type: string
          p_ip_address?: unknown
          p_new_values?: Json
          p_old_values?: Json
          p_user_agent?: string
        }
        Returns: string
      }
      map_provider_status: {
        Args: { p_provider: string; p_provider_status: string }
        Returns: string
      }
      post_purchase_receipt: {
        Args: {
          p_business_id: string
          p_idempotency_key: string
          p_lines: Json
          p_order_id: string
          p_receiving_employee_id: string
          p_update_current_cost?: boolean
        }
        Returns: Json
      }
      products_needing_notifications: {
        Args: {
          p_business_id: string
          p_default_low_threshold: number
          p_expiration_days: number
          p_expiration_enabled: boolean
          p_limit?: number
          p_low_stock_enabled: boolean
        }
        Returns: {
          business_id: string
          expiration_date: string
          id: string
          low_stock_threshold: number
          name: string
          needs_expiration: boolean
          needs_low_stock: boolean
          quantity: number
        }[]
      }
      reports_aggregate: {
        Args: { business_id: string; date_from: string; date_to: string }
        Returns: Json
      }
      /**
       * Prepared in docs/v2/employee-sales-report-history.UNAPPLIED.sql.
       * The client does not call it while V2_REPORTS_SQL_READY is false.
       */
      employee_sales_report: {
        Args: { p_business_id: string; p_from: string; p_to: string }
        Returns: Json
      }
      require_active_business: {
        Args: { p_business_id: string }
        Returns: boolean
      }
      require_premium: { Args: { p_business_id: string }; Returns: boolean }
      /**
       * Prepared in docs/v2/inventory-lifecycle.UNAPPLIED.sql. Not deployed.
       */
      record_customer_return: {
        Args: {
          p_business_id: string
          p_disposition: string
          p_idempotency_key: string
          p_notes?: string | null
          p_original_action_id: string
          p_quantity: number
          p_reactivate?: boolean
        }
        Returns: Json
      }
      /**
       * Prepared in docs/v2/legacy-sale-atomic.UNAPPLIED.sql.
       * Not deployed. The dialog does not call it while LEGACY_SALE_ATOMIC_READY is false.
       */
      record_legacy_sale: {
        Args: {
          p_business_id: string
          p_idempotency_key: string
          p_notes?: string | null
          p_product_id: string
          p_quantity: number
          p_sale_total_ils: number
          p_salesperson_employee_id?: string | null
        }
        Returns: Json
      }
      /**
       * Prepared in docs/v2/inventory-lifecycle.UNAPPLIED.sql. Not deployed.
       * The live purchase and stock screens do not call these while their flags are false.
       */
      record_purchase_receipt: {
        Args: {
          p_business_id: string
          p_idempotency_key: string
          p_notes?: string | null
          p_product_id: string
          p_quantity: number
          p_supplier_id?: string | null
          p_unit_cost?: number | null
        }
        Returns: Json
      }
      record_stock_adjustment: {
        Args: {
          p_business_id: string
          p_idempotency_key: string
          p_notes?: string | null
          p_product_id: string
          p_quantity_changed: number
          p_reason: string
        }
        Returns: Json
      }
      record_supplier_return: {
        Args: {
          p_business_id: string
          p_idempotency_key: string
          p_notes?: string | null
          p_product_id: string
          p_quantity: number
          p_reason: string
          p_supplier_id: string
        }
        Returns: Json
      }
      /**
       * Prepared in docs/v2/supplier-return-dispatch.UNAPPLIED.sql. Not deployed.
       * The returns screen does not call this while SUPPLIER_RETURN_DISPATCH_READY is false.
       */
      confirm_supplier_return_dispatch: {
        Args: {
          p_business_id: string
          p_idempotency_key: string
          p_lines: Json
          p_notes?: string | null
          p_reason: string
          p_supplier_id: string
        }
        Returns: Json
      }
      /**
       * Prepared in docs/v2/supplier-return-reservation.UNAPPLIED.sql. Not deployed.
       * reserve changes quantity_reserved only. release reverses that reservation.
       * dispatch_reserved decreases quantity and quantity_reserved together, once.
       */
      reserve_supplier_return: {
        Args: {
          p_business_id: string
          p_idempotency_key: string
          p_lines: Json
          p_notes?: string | null
          p_reason: string
          p_supplier_id: string
        }
        Returns: Json
      }
      release_supplier_return_reservation: {
        Args: { p_business_id: string; p_reservation_id: string }
        Returns: Json
      }
      dispatch_reserved_supplier_return: {
        Args: { p_business_id: string; p_reservation_id: string }
        Returns: Json
      }
      reverse_inventory_action: { Args: { p_action_id: string; p_reactivate?: boolean }; Returns: Json }
      reverse_quick_sale: {
        Args: { p_business_id: string; p_reactivate?: boolean; p_transaction_id: string }
        Returns: Json
      }
      save_purchase_order: {
        Args: {
          p_business_id: string
          p_confirm: boolean
          p_employee_id: string
          p_expected_on?: string
          p_expected_version?: number
          p_idempotency_key: string
          p_lines: Json
          p_notes?: string
          p_order_id?: string
          p_ordered_on: string
          p_supplier_id: string
          p_supplier_reference?: string
        }
        Returns: Json
      }
      score_procurement_quotes: {
        Args: { p_request_id: string }
        Returns: undefined
      }
      search_products: {
        Args: {
          business_uuid?: string
          limit_count?: number
          search_term?: string
        }
        Returns: {
          barcode: string
          category_name: string
          cost: number
          expiration_date: string
          id: string
          location: string
          name: string
          price: number
          quantity: number
          search_rank: number
          supplier_name: string
        }[]
      }
      search_users_for_admin: {
        Args: { search_pattern: string }
        Returns: {
          created_at: string
          email: string
          first_name: string
          is_active: boolean
          last_name: string
          user_id: string
        }[]
      }
      supplier_purchases_by_period: {
        Args: {
          p_business_id: string
          p_date_from: string
          p_date_to: string
          p_limit?: number
        }
        Returns: Json
      }
      text_to_bytea: { Args: { data: string }; Returns: string }
      toggle_user_active_status: {
        Args: { target_user_id: string }
        Returns: boolean
      }
      upsert_business_subscription_from_provider: {
        Args: {
          p_business_id: string
          p_current_period_end: string
          p_metadata: Json
          p_payment_provider: string
          p_plan_id: string
          p_provider_customer_id: string
          p_provider_payment_id: string
          p_provider_status: string
          p_provider_subscription_id: string
          p_status: string
          p_user_id: string
        }
        Returns: string
      }
      urlencode:
        | { Args: { data: Json }; Returns: string }
        | {
            Args: { string: string }
            Returns: {
              error: true
            } & "Could not choose the best candidate function between: public.urlencode(string => bytea), public.urlencode(string => varchar). Try renaming the parameters or the function itself in the database so function overloading can be resolved"
          }
        | {
            Args: { string: string }
            Returns: {
              error: true
            } & "Could not choose the best candidate function between: public.urlencode(string => bytea), public.urlencode(string => varchar). Try renaming the parameters or the function itself in the database so function overloading can be resolved"
          }
      user_has_business_access: {
        Args: { user_uuid?: string }
        Returns: boolean
      }
      yoy_financials: {
        Args: { p_business_id: string; p_years?: number }
        Returns: Json
      }
    }
    Enums: {
      support_level: "basic" | "standard" | "advanced" | "vip"
      user_role:
        | "admin"
        | "free_user"
        | "pro_starter_user"
        | "smart_master_user"
        | "elite_pilot_user"
        | "OWNER"
    }
    CompositeTypes: {
      http_header: {
        field: string | null
        value: string | null
      }
      http_request: {
        method: unknown
        uri: string | null
        headers: Database["public"]["CompositeTypes"]["http_header"][] | null
        content_type: string | null
        content: string | null
      }
      http_response: {
        status: number | null
        content_type: string | null
        headers: Database["public"]["CompositeTypes"]["http_header"][] | null
        content: string | null
      }
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {
      support_level: ["basic", "standard", "advanced", "vip"],
      user_role: [
        "admin",
        "free_user",
        "pro_starter_user",
        "smart_master_user",
        "elite_pilot_user",
        "OWNER",
      ],
    },
  },
} as const
