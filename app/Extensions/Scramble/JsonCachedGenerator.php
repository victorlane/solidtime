<?php

declare(strict_types=1);

namespace App\Extensions\Scramble;

use Dedoc\Scramble\CacheableGenerator;
use Dedoc\Scramble\Generator;
use Dedoc\Scramble\GeneratorConfig;
use Dedoc\Scramble\GeneratorResult;
use Illuminate\Support\Facades\Cache;
use JsonException;

/**
 * Caches the OpenAPI document as a JSON string instead of a serialized object.
 *
 * Scramble's own cache stores a serialized GeneratorResult. This app sets
 * `cache.serializable_classes` to false (Laravel's protection against gadget chains when the
 * APP_KEY leaks), so that object can never be read back: it comes out as __PHP_Incomplete_Class,
 * Scramble treats it as a miss, and `/docs/api` regenerates the document on every request, which
 * takes about five seconds. A JSON string needs no object unserialization.
 *
 * Bound in place of CacheableGenerator, which both documentation routes resolve from the
 * container. The cache key is Scramble's, so `scramble:clear` (run by `optimize:clear`) clears it.
 */
class JsonCachedGenerator extends CacheableGenerator
{
    public function __construct(
        private readonly Generator $documentGenerator,
    ) {
        parent::__construct($documentGenerator);
    }

    public function generate(GeneratorConfig $config): GeneratorResult
    {
        $document = self::cachedDocument($config);
        if ($document !== null) {
            return new CachedDocumentResult($document);
        }

        return $this->documentGenerator->generate($config);
    }

    /**
     * Generate the document for the given API and cache it.
     *
     * @throws JsonException
     */
    public static function warm(Generator $generator, GeneratorConfig $config): void
    {
        $location = self::cacheLocation($config);
        if ($location === null) {
            return;
        }

        [$store, $key] = $location;
        $document = json_encode($generator->generate($config)->spec(), JSON_THROW_ON_ERROR);
        Cache::store($store)->forever($key, $document);
    }

    /**
     * @return array<mixed, mixed>|null
     */
    private static function cachedDocument(GeneratorConfig $config): ?array
    {
        $location = self::cacheLocation($config);
        if ($location === null) {
            return null;
        }

        [$store, $key] = $location;
        $cached = rescue(fn (): mixed => Cache::store($store)->get($key), report: false);
        if (! is_string($cached)) {
            // Nothing cached, or an object written by Scramble's own `scramble:cache`
            return null;
        }

        // Decoded as objects, not associative arrays: an empty JSON object (for example
        // `"additionalProperties": {}`) would otherwise come back as an empty array and be
        // served as `[]`, which is not valid OpenAPI. Only the top level becomes an array.
        try {
            $document = json_decode($cached, false, flags: JSON_THROW_ON_ERROR);
        } catch (JsonException) {
            return null;
        }

        return is_object($document) ? get_object_vars($document) : null;
    }

    /**
     * @return array{string, string}|null
     */
    private static function cacheLocation(GeneratorConfig $config): ?array
    {
        $store = config('scramble.cache.store');
        $key = config('scramble.cache.key');
        if (! is_string($store) || ! is_string($key)) {
            return null;
        }

        return [$store, $key.':'.$config->name];
    }
}
