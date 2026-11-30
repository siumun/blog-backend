module Api
  module V1
    class PostsController< ApplicationController
      # Number + cursor pagination, newest first, ordered by (publication_date DESC, id DESC).
      #
      # Exactly one way of locating the page (checked in this order):
      #   anchor_date + anchor_id  -> page that STARTS at this post (inclusive). Used on refresh,
      #                               so you stay on the same posts even if new ones arrived.
      #   after_date  + after_id   -> next page: posts older than this post (exclusive).
      #   before_date + before_id  -> previous page: posts newer than this post (exclusive).
      #   page                     -> jump to a page number (offset based).
      #   (nothing)                -> newest page.
      #
      # The page number in the response is always recomputed from how many posts are newer
      # than the first post shown, so it moves (e.g. 1 -> 51) when new posts come in.
      def index
        per_page = params[:per_page].to_i
        per_page = 10 if per_page <= 0
        per_page = [per_page, 50].min

        begin
          anchor = cursor_param(:anchor)
          after = cursor_param(:after)
          before = cursor_param(:before)
        rescue ArgumentError, TypeError
          return render json: { error: "Invalid cursor" }, status: :bad_request
        end

        scope = Post.where(status: :published)
        newest_first = scope.order(publication_date: :desc, id: :desc)
        total_count = scope.count
        total_pages = [(total_count.to_f / per_page).ceil, 1].max

        posts =
          if anchor
            newest_first.where("(publication_date, id) <= (?, ?)", anchor[:date], anchor[:id])
                        .limit(per_page).to_a
          elsif after
            newest_first.where("(publication_date, id) < (?, ?)", after[:date], after[:id])
                        .limit(per_page).to_a
          elsif before
            newer = scope.where("(publication_date, id) > (?, ?)", before[:date], before[:id])
                         .order(publication_date: :asc, id: :asc)
                         .limit(per_page).to_a.reverse
            # Fewer than a full page left above us: just show the real first page.
            newer.length < per_page ? newest_first.limit(per_page).to_a : newer
          elsif params[:page].present?
            page = params[:page].to_i.clamp(1, total_pages)
            newest_first.offset((page - 1) * per_page).limit(per_page).to_a
          else
            newest_first.limit(per_page).to_a
          end

        first_post = posts.first
        last_post = posts.last

        newer_count = first_post ? scope.where("(publication_date, id) > (?, ?)", first_post.publication_date, first_post.id).count : 0
        has_next = last_post ? scope.where("(publication_date, id) < (?, ?)", last_post.publication_date, last_post.id).exists? : false

        render json: {
          page: newer_count / per_page + 1,
          total_pages: total_pages,
          total_count: total_count,
          has_prev: newer_count.positive?,
          has_next: has_next,
          # Cursor of the first post on this page: put it in the URL as anchor_*, and use it as before_* for "Previous".
          anchor_cursor: cursor_for(first_post),
          # Cursor of the last post on this page: use it as after_* for "Next".
          next_cursor: has_next ? cursor_for(last_post) : nil,
          posts: posts.as_json(
            only: [
              :id,
              :title,
              :slug,
              :excerpt,
              :view_count,
              :publication_date
            ],
            methods: [:top_image_url]
          )
        }
      end

      def show
        @post = Post.find_by!(slug: params[:slug], status: :published)
        @post.increment!(:view_count)

        render json: {
          post: @post.as_json(
            only: [
              :id,
              :title,
              :slug,
              :excerpt,
              :body,
              :view_count,
              :publication_date,
              :status
            ],
            include: {
              post_tags: {
                include:{
                  tag: {
                    only: [:id, :name, :slug]
                  }
                }
              }
            },
            methods: [:top_image_url]
          )
        }
      end

      private

      # Reads "<prefix>_date" + "<prefix>_id" from params. Returns nil when either is missing,
      # raises ArgumentError when they are malformed.
      def cursor_param(prefix)
        date = params[:"#{prefix}_date"]
        id = params[:"#{prefix}_id"]
        return nil if date.blank? || id.blank?

        { date: Time.iso8601(date), id: Integer(id, 10) }
      end

      # Microsecond precision (iso8601(6)) matters: Postgres stores microseconds, and the default
      # JSON encoding only keeps milliseconds, which made the cursor skip posts.
      def cursor_for(post)
        return nil unless post

        { cursor_date: post.publication_date.iso8601(6), cursor_id: post.id }
      end
    end
  end
end
