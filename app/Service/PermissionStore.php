<?php

declare(strict_types=1);

namespace App\Service;

use App\Models\Member;
use App\Models\Organization;
use App\Models\User;
use App\Service\Auth\Actor;
use App\Service\Auth\ActorResolver;
use App\Service\Auth\UserActor;

class PermissionStore
{
    public function __construct(
        private readonly ActorResolver $actorResolver = new ActorResolver,
    ) {}

    /**
     * @var array<string, array{name: string, permissions: array<string>, description: string}>
     */
    private const array ROLE_DEFINITIONS = [
        'owner' => [
            'name' => 'Owner',
            'permissions' => [
                'charts:view:own',
                'charts:view:all',
                'projects:view',
                'projects:view:all',
                'projects:create',
                'projects:update',
                'projects:delete',
                'project-members:view',
                'project-members:create',
                'project-members:update',
                'project-members:delete',
                'tasks:view',
                'tasks:view:all',
                'tasks:create',
                'tasks:create:all',
                'tasks:update',
                'tasks:update:all',
                'tasks:delete',
                'tasks:delete:all',
                'time-entries:view:all',
                'time-entries:create:all',
                'time-entries:update:all',
                'time-entries:delete:all',
                'time-entries:view:own',
                'time-entries:create:own',
                'time-entries:update:own',
                'time-entries:delete:own',
                'tags:view',
                'tags:create',
                'tags:update',
                'tags:delete',
                'clients:view',
                'clients:view:all',
                'clients:create',
                'clients:update',
                'clients:delete',
                'retainers:view',
                'retainers:create',
                'retainers:update',
                'retainers:delete',
                'organizations:view',
                'organizations:update',
                'organizations:delete',
                'import',
                'export',
                'invitations:view',
                'invitations:create',
                'invitations:resend',
                'invitations:remove',
                'members:view',
                'members:invite-placeholder',
                'members:change-ownership',
                'members:make-placeholder',
                'members:merge-into',
                'members:update',
                'members:delete',
                'billing',
                'reports:view',
                'reports:create',
                'reports:update',
                'reports:delete',
                'goals:view:own',
                'goals:create:own',
                'goals:update:own',
                'goals:delete:own',
                'goals:view:organization-type',
                'goals:create:organization-type',
                'goals:update:organization-type',
                'goals:delete:organization-type',
                'invoices:view',
                'invoices:create',
                'invoices:update',
                'invoices:download',
                'invoices:delete',
                'invoice-recipients:view',
                'invoice-recipients:create',
                'invoice-recipients:update',
                'invoice-recipients:delete',
                'invoice-settings:view',
                'invoice-settings:update',
            ],
            'description' => 'Owner users can perform any action. There is only one owner per organization.',
        ],
        'admin' => [
            'name' => 'Administrator',
            'permissions' => [
                'charts:view:own',
                'charts:view:all',
                'projects:view',
                'projects:view:all',
                'projects:create',
                'projects:update',
                'projects:delete',
                'project-members:view',
                'project-members:create',
                'project-members:update',
                'project-members:delete',
                'tasks:view',
                'tasks:view:all',
                'tasks:create',
                'tasks:create:all',
                'tasks:update',
                'tasks:update:all',
                'tasks:delete',
                'tasks:delete:all',
                'time-entries:view:all',
                'time-entries:create:all',
                'time-entries:update:all',
                'time-entries:delete:all',
                'time-entries:view:own',
                'time-entries:create:own',
                'time-entries:update:own',
                'time-entries:delete:own',
                'tags:view',
                'tags:create',
                'tags:update',
                'tags:delete',
                'clients:view',
                'clients:view:all',
                'clients:create',
                'clients:update',
                'clients:delete',
                'retainers:view',
                'retainers:create',
                'retainers:update',
                'retainers:delete',
                'organizations:view',
                'organizations:update',
                'import',
                'export',
                'invitations:view',
                'invitations:create',
                'invitations:resend',
                'invitations:remove',
                'members:view',
                'members:invite-placeholder',
                'members:make-placeholder',
                'members:merge-into',
                'members:delete',
                'members:update',
                'reports:view',
                'reports:create',
                'reports:update',
                'reports:delete',
                'goals:view:own',
                'goals:create:own',
                'goals:update:own',
                'goals:delete:own',
                'goals:view:organization-type',
                'goals:create:organization-type',
                'goals:update:organization-type',
                'goals:delete:organization-type',
                'invoices:view',
                'invoices:create',
                'invoices:update',
                'invoices:download',
                'invoices:delete',
                'invoice-recipients:view',
                'invoice-recipients:create',
                'invoice-recipients:update',
                'invoice-recipients:delete',
                'invoice-settings:view',
                'invoice-settings:update',
            ],
            'description' => 'Administrator users can perform any action, except accessing the billing dashboard.',
        ],
        'manager' => [
            'name' => 'Manager',
            'permissions' => [
                'charts:view:own',
                'charts:view:all',
                'projects:view',
                'projects:view:all',
                'projects:create',
                'projects:update',
                'projects:delete',
                'project-members:view',
                'project-members:create',
                'project-members:update',
                'project-members:delete',
                'tasks:view',
                'tasks:view:all',
                'tasks:create',
                'tasks:create:all',
                'tasks:update',
                'tasks:update:all',
                'tasks:delete',
                'tasks:delete:all',
                'time-entries:view:all',
                'time-entries:create:all',
                'time-entries:update:all',
                'time-entries:delete:all',
                'time-entries:view:own',
                'time-entries:create:own',
                'time-entries:update:own',
                'time-entries:delete:own',
                'tags:view',
                'tags:create',
                'tags:update',
                'tags:delete',
                'clients:view',
                'clients:view:all',
                'clients:create',
                'clients:update',
                'clients:delete',
                'retainers:view',
                'retainers:create',
                'retainers:update',
                'retainers:delete',
                'organizations:view',
                'invitations:view',
                'members:view',
                'reports:view',
                'reports:create',
                'reports:update',
                'reports:delete',
                'goals:view:own',
                'goals:create:own',
                'goals:update:own',
                'goals:delete:own',
                'goals:view:organization-type',
                'goals:create:organization-type',
                'goals:update:organization-type',
                'goals:delete:organization-type',
                'invoices:view',
                'invoices:create',
                'invoices:update',
                'invoices:download',
                'invoices:delete',
                'invoice-recipients:view',
                'invoice-recipients:create',
                'invoice-recipients:update',
                'invoice-recipients:delete',
                'invoice-settings:view',
                'invoice-settings:update',
            ],
            'description' => 'Managers have full access to all projects, time entries, ect. but cannot manage the organization (add/remove member, edit the organization, ect.).',
        ],
        'employee' => [
            'name' => 'Employee',
            'permissions' => [
                'charts:view:own',
                'projects:view',
                'tags:view',
                'tasks:view',
                'clients:view',
                'retainers:view',
                'time-entries:view:own',
                'time-entries:create:own',
                'time-entries:update:own',
                'time-entries:delete:own',
                'organizations:view',
                'goals:view:own',
                'goals:create:own',
                'goals:update:own',
                'goals:delete:own',
            ],
            'description' => 'Employees have the ability to read, create, and update their own time entries, they can see the projects that they are members of and the clients they are assigned to.',
        ],
        'placeholder' => [
            'name' => 'Placeholder',
            'permissions' => [],
            'description' => 'Placeholders are used for importing data. They cannot log in and have no permissions.',
        ],
    ];

    /**
     * @var array<string, array<string>>
     */
    private static array $customRolePermissions = [];

    /**
     * @var array<string, array<string>>
     */
    private array $permissionCache = [];

    /**
     * @var array<string, Member>
     */
    private array $memberCache = [];

    public function clear(): void
    {
        $this->permissionCache = [];
        $this->memberCache = [];
    }

    /**
     * @return array<string, array{name: string, permissions: array<string>, description: string}>
     */
    public static function roleDefinitions(): array
    {
        return self::ROLE_DEFINITIONS;
    }

    /**
     * @param  array<string>  $permissions
     */
    public static function registerCustomRole(string $role, array $permissions): void
    {
        self::$customRolePermissions[$role] = $permissions;
    }

    public static function resetCustomRoles(): void
    {
        self::$customRolePermissions = [];
    }

    /**
     * @return array<string>
     */
    public static function permissionsForRole(string $role): array
    {
        return self::$customRolePermissions[$role]
            ?? self::ROLE_DEFINITIONS[$role]['permissions']
            ?? [];
    }

    public function has(Organization $organization, string $permission): bool
    {
        return in_array($permission, $this->getPermissions($organization), true);
    }

    public function userHas(Organization $organization, User $user, string $permission): bool
    {
        return in_array($permission, $this->permissionsForActor(new UserActor($user), $organization), true);
    }

    /**
     * Whether whoever is acting on the current request (a user or an organization API key)
     * belongs to the organization. Upstream checks Auth::user() here; this fork resolves the
     * actor instead, so organization API keys, which have no user, are not rejected.
     */
    public function isMember(Organization $organization): bool
    {
        $actor = $this->actorResolver->resolve();
        if ($actor instanceof UserActor) {
            // Loads and caches the membership, so the permission checks that follow need no query.
            return $this->getMember($organization, $actor->user) !== null;
        }

        return $actor !== null && $actor->belongsTo($organization);
    }

    /**
     * The permissions an actor has within an organization, resolved once per actor and organization.
     *
     * @return array<string>
     */
    private function permissionsForActor(Actor $actor, Organization $organization): array
    {
        if ($actor instanceof UserActor) {
            return $this->permissionsForUser($actor->user, $organization);
        }

        $key = $actor->cacheKey().'|'.$organization->getKey();

        if (! isset($this->permissionCache[$key])) {
            $this->permissionCache[$key] = $actor->belongsTo($organization)
                ? $actor->permissionsFor($organization)
                : [];
        }

        return $this->permissionCache[$key];
    }

    /**
     * The permissions of a user, derived from their cached membership. One query per user and
     * organization per request. A missing membership is not cached, so one created later in the
     * same request is picked up.
     *
     * @return array<string>
     */
    private function permissionsForUser(User $user, Organization $organization): array
    {
        $key = (new UserActor($user))->cacheKey().'|'.$organization->getKey();
        if (isset($this->permissionCache[$key])) {
            return $this->permissionCache[$key];
        }

        $member = $this->getMember($organization, $user);
        if ($member === null) {
            return [];
        }

        return $this->permissionCache[$key] = UserActor::permissionsForMemberRole($member->role, $organization);
    }

    /**
     * The membership of the user in the organization, cached for the rest of the request.
     */
    public function getMember(Organization $organization, User $user): ?Member
    {
        $cacheKey = $user->getKey().'|'.$organization->getKey();
        if (isset($this->memberCache[$cacheKey])) {
            return $this->memberCache[$cacheKey];
        }

        $member = Member::query()
            ->whereBelongsTo($organization, 'organization')
            ->whereBelongsTo($user, 'user')
            ->first();

        if ($member !== null) {
            $this->memberCache[$cacheKey] = $member;
        }

        return $member;
    }

    /**
     * The permissions whoever is acting on the current request has within an organization.
     *
     * @return array<string>
     */
    public function getPermissions(Organization $organization): array
    {
        $actor = $this->actorResolver->resolve();
        if ($actor === null) {
            return [];
        }

        return $this->permissionsForActor($actor, $organization);
    }
}
