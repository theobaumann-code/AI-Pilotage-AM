class UsersController < ApplicationController
  before_action :require_admin!

  LAST_ADMIN_ALERT = "Impossible : il doit rester au moins un administrateur actif.".freeze

  # No hard delete: a User with active companies can't be destroyed (see User#companies,
  # dependent: :restrict_with_error) - deactivating is the safe equivalent of the original's "delete AM".
  # The role and the access are picked separately; an access left blank takes the one the role suggests
  # (User::DEFAULT_ACCESS_BY_ROLE).
  def create
    attrs = user_params
    attrs.delete(:access) if attrs[:access].blank?
    user = User.new(attrs)
    if user.save
      redirect_to gestion_droits_path, notice: "#{user.name} ajouté. Il peut se connecter avec son compte Google professionnel."
    else
      redirect_to gestion_droits_path, alert: user.errors.full_messages.to_sentence
    end
  end

  # The ✎ panel of Gestion des droits: name, Google e-mail, role and access, all in one form.
  def update
    user = User.find(params[:id])
    attrs = user_params
    attrs.delete(:access) if attrs[:access].blank?

    if attrs.key?(:access) && attrs[:access] != User::ACCESS_ADMIN && last_active_admin?(user)
      return redirect_to gestion_droits_path, alert: LAST_ADMIN_ALERT
    end

    # Back to Gestion des droits - if the editor just demoted themself, that page's own require_admin! bounces
    # them on to root.
    if user.update(attrs)
      redirect_to gestion_droits_path, notice: "#{user.name} mis à jour (#{user.role_label}, accès #{user.access})."
    else
      redirect_to gestion_droits_path, alert: user.errors.full_messages.to_sentence
    end
  rescue ActiveRecord::RecordNotFound
    redirect_to gestion_droits_path, alert: "Utilisateur introuvable."
  end

  def destroy
    user = User.find(params[:id])
    return redirect_to gestion_droits_path, alert: LAST_ADMIN_ALERT if last_active_admin?(user)

    user.update!(active: false)
    redirect_to gestion_droits_path, notice: "#{user.name} désactivé."
  rescue ActiveRecord::RecordNotFound
    redirect_to gestion_droits_path, alert: "Utilisateur introuvable."
  end

  private

  # True once `user` is the ONLY thing standing between the app and having zero active admins - checked before
  # anything that could take admin access away from them, so the app never ends up with nobody able to manage it.
  def last_active_admin?(user)
    user.admin? && User.where(admin: true, active: true).count <= 1
  end

  def user_params
    params.require(:user).permit(:name, :email, :role, :access)
  end
end
