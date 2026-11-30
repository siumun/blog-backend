module Api
  module V1
    class PostsController< ApplicationController
      
      def index
        Rails.logger.info "CHECKPOINT 1: index started"

        per_page = 10

        if params[:snapshot_id].present?
          snapshot_id = Integer(params[:snapshot_id], exception: false)

          unless snapshot_id && snapshot_id >= 0
            return render json: { error: "Invalid snapshot_id" },
                          status: :bad_request
          end
        else
          snapshot_id = Post.where(status: :published).maximum(:id) || 0
        end

        cursor_date = params[:cursor_date]
        cursor_id = params[:cursor_id]

        @posts = Post.where(status: :published)
                    .where("id <= ?", snapshot_id)
                    .order(publication_date: :desc, id: :desc)

        Rails.logger.info "CHECKPOINT 2: relation created"

        if cursor_date.present? && cursor_id.present?
          begin
            cursor_date = Time.zone.iso8601(cursor_date)
            cursor_id = Integer(cursor_id)
          rescue ArgumentError, TypeError
            return render json: { error: "Invalid cursor" },
                          status: :bad_request
          end

          @posts = @posts.where(
            "publication_date < ? OR (publication_date = ? AND id < ?)",
            cursor_date,
            cursor_date,
            cursor_id
          )
        elsif cursor_date.present? || cursor_id.present?
          return render json: { error: "Incomplete cursor" },
                        status: :bad_request
        end

        posts = @posts.limit(per_page + 1).to_a

        has_more = posts.length > per_page

        Rails.logger.info "CHECKPOINT 3: posts loaded"

        posts = posts.first(per_page)

        next_cursor = if has_more && posts.any?
          {
            cursor_date: posts.last.publication_date.iso8601(6),
            cursor_id: posts.last.id
          }
        else
          nil
        end

        render json: {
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
          ),
          pagination: {
            snapshot_id: snapshot_id,
            next_cursor: next_cursor,
            has_more: has_more
          }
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

    end
  end
end
