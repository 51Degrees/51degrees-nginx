/* *********************************************************************
 * This Original Work is copyright of 51 Degrees Mobile Experts Limited.
 * Copyright 2026 51 Degrees Mobile Experts Limited, Davidson House,
 * Forbury Square, Reading, Berkshire, United Kingdom RG1 3EU.
 *
 * This Original Work is licensed under the European Union Public Licence
 * (EUPL) v.1.2 and is subject to its terms as set out below.
 *
 * If a copy of the EUPL was not distributed with this file, You can obtain
 * one at https://opensource.org/licenses/EUPL-1.2.
 *
 * The 'Compatible Licences' set out in the Appendix to the EUPL (as may be
 * amended by the European Commission) shall be deemed incompatible for
 * the purposes of the Work and the provisions of the compatibility
 * clause in Article 5 of the EUPL shall not apply.
 *
 * If using the Work as, or as part of, a network application, by
 * including the attribution notice(s) required under Article 5 of the EUPL
 * in the end user terms of the application under an appropriate heading,
 * such notice(s) shall fulfill the requirements of that article.
 * ********************************************************************* */

#include <nginx.h>
#include <ngx_config.h>
#include <ngx_core.h>
#include <ngx_http.h>
#include <ngx_rbtree.h>
#include <ngx_string.h>
#include <inttypes.h>
#include "src/hash/hash.h"
#include "src/webbotauth.h"
#undef MAP_TYPE
#include "src/hash/fiftyone.h"

/**
 * @defgroup ngx_http_51D_module 51Degrees Device Detection Nginx Module
 * Internals
 *
 * @{
 */
 
/**
 * Default data file to use.
 */
#define FIFTYONE_DEGREES_DEFAULTFILE (u_char*) "51Degrees-LiteV4.1.hash"

#ifndef FIFTYONE_DEGREES_PROPERTY_NOT_AVAILABLE
/**
 * Default property value if it is not available or no match is found.
 */
#define FIFTYONE_DEGREES_PROPERTY_NOT_AVAILABLE "NoMatch"
#endif

#ifndef FIFTYONE_DEGREES_JAVASCRIPT_NOT_AVAILABLE
/**
 * Default Javascript content if it is not available or no match is found.
 */
#define FIFTYONE_DEGREES_JAVASCRIPT_NOT_AVAILABLE "/* 51Degrees Javascript not available. */"
#endif

#ifndef FIFTYONE_DEGREES_VALUE_SEPARATOR
/**
 * Default separator.
 */
#define FIFTYONE_DEGREES_VALUE_SEPARATOR (u_char*) ","
#endif

#ifndef FIFTYONE_DEGREES_MAX_STRING
/** 
 * Maximum value string being returned.
 * The biggest Javascript is 11666 so choose a number
 * that is reasonably bigger than as as max length
 */
#define FIFTYONE_DEGREES_MAX_STRING 20000
#endif

#ifndef FIFTYONE_DEGREES_MAX_PROPS_STRING
/**
 * Maxium size of string hold full properties list
 */
#define FIFTYONE_DEGREES_MAX_PROPS_STRING 2048
#endif

#ifndef FIFTYONE_DEGREES_SET_HEADER_PREFIX
/**
 * The SetHeader prefix value.
 */
#define FIFTYONE_DEGREES_SET_HEADER_PREFIX "SetHeader"
#endif

/**
 * NGINX shared memory zone requires minimum of 8 bytes
 * and allocated size has to be power of 2. Any non-
 * conforming value will be rounded up. Thus make this
 * adjustment value account for the extra rounded up
 * memory.
 */
#define FIFTYONE_DEGREES_MEMORY_ADJUSTMENT 1.1

/**
 * True constant.
 */
#define FIFTYONE_DEGREES_TRUE 1

/**
 * False constant.
 */
#define FIFTYONE_DEGREES_FALSE 0

/**
 * 3 Config levels main, server and location.
 */
#define FIFTYONE_DEGREES_CONFIG_LEVELS 3

/**
 * What NGINX prints after the name of a Web Bot Auth directive whose period
 * the C library does not take.
 */
#define NGX_HTTP_51D_PERIOD_MESSAGE "must be no longer than 365 days"

/**
 * Global module declaration.
 */
ngx_module_t ngx_http_51D_module;

// Configuration function declarations.
/**
 * Forward declaration of #ngx_http_51D_create_main_conf.
 */
static void *ngx_http_51D_create_main_conf(ngx_conf_t *cf);
/**
 * Forward declaration of #ngx_http_51D_init_main_conf.
 */
static char *ngx_http_51D_init_main_conf(ngx_conf_t *cf, void *conf);
/**
 * Forward declaration of #ngx_http_51D_create_srv_conf.
 */
static void *ngx_http_51D_create_srv_conf(ngx_conf_t *cf);
/**
 * Forward declaration of #ngx_http_51D_create_loc_conf.
 */
static void *ngx_http_51D_create_loc_conf(ngx_conf_t *cf);
/**
 * Forward declaration of #ngx_http_51D_merge_loc_conf.
 */
static char *ngx_http_51D_merge_loc_conf(ngx_conf_t *cf, void *parent, void *child);
/**
 * Forward declaration of #ngx_http_51D_merge_srv_conf.
 */
static char *ngx_http_51D_merge_srv_conf(ngx_conf_t *cf, void *parent, void *child);

// Set function declarations.
/**
 * Forward declaration of #ngx_http_51D_set_loc_resp.
 */
static char *ngx_http_51D_set_loc_resp(ngx_conf_t* cf, ngx_command_t *cmd, void *conf);
/**
 * Forward declaration of #ngx_http_51D_set_srv_resp.
 */
static char *ngx_http_51D_set_srv_resp(ngx_conf_t* cf, ngx_command_t *cmd, void *conf);
/**
 * Forward declaration of #ngx_http_51D_set_main_resp.
 */
static char *ngx_http_51D_set_main_resp(ngx_conf_t* cf, ngx_command_t *cmd, void *conf);
/**
 * Forward declaration of #ngx_http_51D_set_loc_cdn.
 */
static char *ngx_http_51D_set_loc_cdn(ngx_conf_t* cf, ngx_command_t *cmd, void *conf);
/**
 * Forward declaration of #ngx_http_51D_set_loc.
 */
static char *ngx_http_51D_set_loc(ngx_conf_t* cf, ngx_command_t *cmd, void *conf);
/**
 * Forward declaration of #ngx_http_51D_set_srv.
 */
static char *ngx_http_51D_set_srv(ngx_conf_t* cf, ngx_command_t *cmd, void *conf);
/**
 * Forward declaration of #ngx_http_51D_set_main.
 */
static char *ngx_http_51D_set_main(ngx_conf_t* cf, ngx_command_t *cmd, void *conf);
/**
 * Forward declaration of #ngx_http_51D_check_clock_skew.
 */
static char *ngx_http_51D_check_clock_skew(
	ngx_conf_t *cf, void *post, void *data);
/**
 * Forward declaration of #ngx_http_51D_check_max_lifetime.
 */
static char *ngx_http_51D_check_max_lifetime(
	ngx_conf_t *cf, void *post, void *data);

// Request handler declaration.
/**
 * Forward declaration of #ngx_http_51D_handler.
 */
static ngx_int_t ngx_http_51D_handler(ngx_http_request_t *r);
/**
 * Forward declaration of #ngx_http_51D_sent_headers_handler.
 */
static ngx_int_t ngx_http_51D_sent_headers_handler(ngx_http_request_t *r);
/**
 * Forward declaration of #ngx_http_51D_header_filter.
 */
static ngx_int_t ngx_http_51D_header_filter(ngx_http_request_t *r);
/**
 * Forward declaration of #ngx_http_51D_body_filter.
 */
static ngx_int_t ngx_http_51D_body_filter(ngx_http_request_t *r, ngx_chain_t *in);

/**
 * Declaration of the next header filter function pointer.
 */
static ngx_http_output_header_filter_pt ngx_http_next_header_filter;
/**
 * Declaration of the next body filter function pointer.
 */
static ngx_http_output_body_filter_pt ngx_http_next_body_filter;

/**
 * Pointer to shared memory zones.
 */
static ngx_shm_zone_t *ngx_http_51D_shm_resource_manager;
/**
 * Forward declaration of #ngx_http_51D_init_shm_resource_manager
 */
static ngx_int_t ngx_http_51D_init_shm_resource_manager(ngx_shm_zone_t *shm_zone, void *data);
/**
 * Atomic integer used to ensure a new data set memory zone on each reload.
 */
ngx_atomic_t ngx_http_51D_shm_tag = 1;
/**
 * Count number of current worker processes.
 */
ngx_atomic_t *ngx_http_51D_worker_count;

/**
 * Performance profiles.
 */
typedef enum ngx_http_51D_performance_profile_e ngx_http_51D_performance_profile;

/**
 * Performance profiles enumerator.
 * NOTE: Only in_memory is currently supported.
 */
enum ngx_http_51D_performance_profile_e {
	ngx_http_51D_profile_in_memory = 1,
	ngx_http_51D_profile_high_performance,
	ngx_http_51D_profile_low_memory,
	ngx_http_51D_profile_balanced,
	ngx_http_51D_profile_balanced_temp
};

/**
 * Multi-header detection mode.
 * See `ngx_http_51D_multi_mode_bits` 
 * and `ngx_http_51D_multi_mode_masks` below.
 */
typedef ngx_uint_t ngx_http_51D_multi_header_mode;

/**
 * Multi-header detection mode bits enumerator.
 * Describes bit flag meanings for `ngx_http_51D_multi_header_mode`.
 */
enum ngx_http_51D_multi_mode_bits {
	ngx_http_51D_multi_mode_bit_ua_only = 0,
	ngx_http_51D_multi_mode_bit_client_hints,
	ngx_http_51D_multi_mode_bit_all_evidence,
	ngx_http_51D_multi_mode_bits_count,
};

/**
 * Multi-header detection mode masks enumerator.
 * Describes bit flag combination meanings for `ngx_http_51D_multi_header_mode`.
 */
enum ngx_http_51D_multi_mode_masks {
	ngx_http_51D_multi_mode_mask_ua_only 	  = 1 << ngx_http_51D_multi_mode_bit_ua_only,
	ngx_http_51D_multi_mode_mask_client_hints = 1 << ngx_http_51D_multi_mode_bit_client_hints,
	ngx_http_51D_multi_mode_mask_all_evidence = 1 << ngx_http_51D_multi_mode_bit_all_evidence,

	ngx_http_51D_multi_mode_mask_non_ua_only  = ((1 << ngx_http_51D_multi_mode_bits_count) - 1) & ~ngx_http_51D_multi_mode_mask_ua_only,
};

static const char * const NGX_HTTP_51D_HEADER_PREFIX_CLIENT_HINT = "Sec-CH-UA-";
static const char * const NGX_HTTP_51D_HEADER_USER_AGENT = "User-Agent";
static const char * const NGX_HTTP_51D_HEADER_SIGNATURE = "Signature";
static const char * const NGX_HTTP_51D_HEADER_SIGNATURE_INPUT =
	"Signature-Input";
static const char * const NGX_HTTP_51D_HEADER_SIGNATURE_AGENT =
	"Signature-Agent";

/**
 * Structure containing details of a specific header to be set as per the
 * config file.
 */
typedef struct ngx_http_51D_data_to_set_t ngx_http_51D_data_to_set;

struct ngx_http_51D_data_to_set_t {
    ngx_http_51D_multi_header_mode multi;   /**< Bit mask: what headers to use. */
    ngx_uint_t propertyCount;               /**< The number of properties in the
                                                 property array. */
    ngx_str_t **property;                   /**< Array of properties to set. */
    ngx_str_t headerName;                   /**< The header name to set. */
    ngx_str_t lowerHeaderName;              /**< The header name in lower case. */
    ngx_str_t variableName;                 /**< The name of the variable to use
                                                 a User-Agent */
    ngx_http_51D_data_to_set *next;         /**< The next header in the list. */
};

/**
 * Match config structure set from the config file.
 */
typedef struct {
	ngx_http_51D_multi_header_mode multiMask;   /**< Bit mask. Indicates which
	                                       	  		 multiple HTTP header match
													 modes are in use for this
	                                          		 location. */
    ngx_uint_t setHeaders;				 		/**< Indicates if response headers
											  		 should be set. */
	ngx_uint_t headerCount;              		/**< The number of headers to set. */
    ngx_http_51D_data_to_set *header;    		/**< List of headers to set. */
	ngx_http_51D_data_to_set *body;      		/**< Body to set. There can be only 
											  		 one per config. */
} ngx_http_51D_match_conf_t;

/**
 * Module location config.
 */
typedef struct {
	ngx_http_51D_match_conf_t matchConf; /**< The match to carry out in this
	                                          location. */
} ngx_http_51D_loc_conf_t;

/**
 * Module main config.
 */
typedef struct {
	char properties[FIFTYONE_DEGREES_MAX_PROPS_STRING]; /**< Properties string to
	                                                   initialise the data
	                                                   set with. */
    ngx_str_t dataFile;                           /**< 51Degrees data file. */
	ResultsHash *results;                         /**< 51Degrees results, local
	                                                   to each process. */
	char valueString[FIFTYONE_DEGREES_MAX_STRING]; /**< Result string to hold
												       return javascript */
	ResourceManager *resourceManager;             /**< 51Degrees data set,
                                                       shared across all 
                                                       process'. */
	ngx_uint_t setRespHeaderCount;			  	  /**< Number of response headers
													   to set, local to each to
													   each process. */
	ngx_http_51D_data_to_set *setRespHeader;      /**< Array of headers to set
													   in the response, local
													   to each process. */
	ngx_str_t valueSeparator;                     /**< Match header value
                                                       separator. */
	ngx_uint_t performanceProfile;                /**< 51Degrees
                                                       performance profiles. */
	ngx_uint_t drift;                             /**< 51Degrees drift value to 
                                                       set. */
	ngx_uint_t difference;                        /**< 51Degrees difference value
                                                       to set. */
	ngx_uint_t maxConcurrency;                    /**< 51Degrees max concurrency 
                                                       value to set. */
	ngx_uint_t allowUnmatched;                    /**< 51Degrees flag, whether
                                                       unmatched should be
                                                       allowed. */ 
	ngx_uint_t usePerformanceGraph;               /**< 51Degrees flag, whether
                                                       performance graph should
                                                       be used. */
	ngx_uint_t usePredictiveGraph;                /**< 51Degrees flag, whether
                                                       predictive graph should
                                                       be used. */
	ngx_uint_t respHeadersEnabled;                /**< Whether any
                                                       51D_set_resp_headers
                                                       directive is set to on,
                                                       requiring all data file
                                                       properties. */
	time_t signatureClockSkew;                    /**< Seconds allowed on a Web
                                                       Bot Auth signature's
                                                       created and expires. */
	time_t signatureMaxLifetime;                  /**< Longest time in seconds
                                                       from created to expires,
                                                       or 0 for no limit. */
	ngx_flag_t signatureOlderAgent;               /**< Whether the older form
                                                       of the Signature-Agent
                                                       header is read. */
	fiftyoneDegreesWebBotAuthOptions signatureOptions; /**< The three
                                                       settings above, as the
                                                       C library takes them. */
	fiftyoneDegreesWebBotAuthResult noSignature;  /**< The answer for every
                                                       request with neither
                                                       signature header. */
	fiftyoneDegreesWebBotAuthResult noMemory;     /**< The answer where memory
                                                       runs out before the
                                                       C library can read the
                                                       signature headers. */
	ngx_uint_t signatureNamed;                    /**< Whether a directive names
                                                       a property that the
                                                       signature headers can
                                                       give without the data
                                                       file having it. */
	ngx_uint_t dataPropertyNamed;                 /**< Whether a directive names
                                                       a property that only the
                                                       data file can have. */
	ngx_http_51D_match_conf_t matchConf;          /**< The match to carry out in
	                                                   this block's locations. */
	ngx_shm_zone_t *shmZone;                      /**< The shared memory zone
	                                                   for this configuration's
	                                                   data set. init_module
	                                                   uses it once NGINX has
	                                                   committed to this
	                                                   configuration. */
} ngx_http_51D_main_conf_t;

/**
 * Module server config.
 */
typedef struct {
	ngx_http_51D_match_conf_t matchConf; /**< The match to carry out in this
	                                        server's locations. */
	ngx_array_t *headerNames;            /**< The names in lower case, each an
	                                        ngx_str_t, of the headers that the
	                                        match directives of this server set,
	                                        its locations and the main config
	                                        included. NULL where there are
	                                        none. */
} ngx_http_51D_srv_conf_t;

/**
 * What the module holds for one request.
 *
 * The body is what a 51D_get_javascript_* location serves. The header filter
 * reads it from the request's own match into the request's pool, and the body
 * filter sends it once, in place of any body the content handler or an
 * upstream gives.
 *
 * The signature is what the Web Bot Auth headers say. It is held by the main
 * request, so every match and property of the request shares one reading.
 */
typedef struct {
	ngx_str_t body; /**< The value, or the not available script. */
	ngx_flag_t hasBody; /**< Whether the body has been set. */
	ngx_flag_t sent; /**< Whether the body has been sent. */
	ngx_flag_t signatureRead; /**< Whether the signature has been set. */
	fiftyoneDegreesWebBotAuthResult signature; /**< Its text is part of the
	                                                request's headers. */
} ngx_http_51D_ctx_t;


/**
 * Report the status code returned by one of the 51Degrees APIs.
 * @param log the log to write the error message to.
 * @param status the status code returned by one of the 51Degrees APIs.
 * @param fileName of the data file being used.
 * @return error
 */
static ngx_int_t
report_status(
	ngx_log_t *log,
	StatusCode status,
	const char *fileName) {
	const char *fodMessage = StatusGetMessage(status, fileName);
	if (fodMessage != NULL) {
		char *message =
			(char *)ngx_alloc(
				ngx_strlen("51Degrees ") + ngx_strlen(fodMessage) + 1, log);
		if (message != NULL) {
			if (sprintf(message, "51Degrees %s", fodMessage) > 0) {
				ngx_log_error(NGX_LOG_ERR, log, 0, message);
			}
			else {
				ngx_log_error(
					NGX_LOG_ERR,
					log,
					0,
					"51Degrees failed to construct error message.");
			}
			ngx_free(message);
		}
		else {
			ngx_log_error(
				NGX_LOG_ERR,
				log,
				0,
				"51Degrees failed to allocate memory for error message.");
		}
		free((char *)fodMessage);
	}
	return NGX_ERROR;
}

/**
 * Report the insufficient memory since memory allocation is a common
 * activity.
 * @param log the log to write the message to.
 * @return error
 */
static ngx_int_t
report_insufficient_memory_status(
	ngx_log_t *log) {
	return report_status(
		log,
		FIFTYONE_DEGREES_STATUS_INSUFFICIENT_MEMORY,
		"");
}

/**
 * Get a fiftyoneDegreesConfigHash instance based on the main configuration
 * @param fdmcf main configuration
 * @return fiftyoneDegreesConfigHash instance
 */
static ConfigHash
get_config_hash(ngx_http_51D_main_conf_t *fdmcf) {
	ConfigHash config;
	// Determine performance profile
	switch (fdmcf->performanceProfile) {
		case ngx_http_51D_profile_in_memory:
			config = HashInMemoryConfig;
			break;
		// Only support the in_memory performance profile
		// as Nginx is meant to be used in a high performance
		// environment.
		//
		// case ngx_http_51D_profile_high_performance:
		// 	config = HashHighPerformanceConfig;
		// 	break;
		// case ngx_http_51D_profile_low_memory:
		// 	config = HashLowMemoryConfig;
		// 	break;
		// case ngx_http_51D_profile_balanced:
		// 	config = HashBalancedConfig;
		// 	break;
		// case ngx_http_51D_profile_balanced_temp:
		// 	config = HashBalancedTempConfig;
		// 	break;
		default:
			// Default to the in_memory profile
			config = HashInMemoryConfig;
			break;
	}

	// Set drift value
	if (fdmcf->drift > 0 && fdmcf->drift != NGX_CONF_UNSET_UINT) {
		config.drift = fdmcf->drift;
	}

	// Set difference value
	if (fdmcf->difference > 0 && fdmcf->difference != NGX_CONF_UNSET_UINT) {
		config.difference = fdmcf->difference;
	}

	// Max concurrency is always set to the number of worker processes
	if (fdmcf->maxConcurrency != NGX_CONF_UNSET_UINT) {
		config.strings.concurrency = fdmcf->maxConcurrency;
		config.components.concurrency = fdmcf->maxConcurrency;
		config.maps.concurrency = fdmcf->maxConcurrency;
		config.properties.concurrency = fdmcf->maxConcurrency;
		config.values.concurrency = fdmcf->maxConcurrency;
		config.profiles.concurrency = fdmcf->maxConcurrency;
		config.rootNodes.concurrency = fdmcf->maxConcurrency;
		config.nodes.concurrency = fdmcf->maxConcurrency;
		config.profileOffsets.concurrency = fdmcf->maxConcurrency;
	}

	// Set allow unmatched
	if (fdmcf->allowUnmatched != NGX_CONF_UNSET_UINT) {
		config.b.allowUnmatched = fdmcf->allowUnmatched == 1 ? true : false;
	}

	// Set use performance graph
	if (fdmcf->usePerformanceGraph != NGX_CONF_UNSET_UINT) {
		config.usePerformanceGraph = 
			fdmcf->usePerformanceGraph == 1 ? true : false;
	}

	// Set use predictive graph
	if (fdmcf->usePredictiveGraph != NGX_CONF_UNSET_UINT) {
		config.usePredictiveGraph =
			fdmcf->usePredictiveGraph == 1 ? true : false;
	}

	return config;
}

/**
 * Get a fiftyoneDegreesPropertiesRequired instance restricted to the
 * properties named in the configuration directives, which are accumulated
 * in the main configuration. Detection only evaluates the components
 * which the required properties belong to, so initialising the data set
 * with all of its properties makes every match considerably more
 * expensive. All of the data file's properties are initialised when no
 * data set properties are named, or when response headers are enabled,
 * as the SetHeader properties used by 51D_set_resp_headers are discovered
 * from the data file rather than named in directives.
 * @param fdmcf main configuration
 * @return fiftyoneDegreesPropertiesRequired instance
 */
static PropertiesRequired
get_properties_hash(ngx_http_51D_main_conf_t *fdmcf) {
	PropertiesRequired properties = PropertiesDefault;
	if (fdmcf->properties[0] != '\0' && fdmcf->respHeadersEnabled == 0) {
		properties.string = (const char *)fdmcf->properties;
	}
	return properties;
}

/**
 * Module post config. Adds the module to the HTTP access phase array, sets the
 * defaults if necessary, and sets the shared memory zones. Added header and
 * body filter to the filter chain for develiring Javascript content upon
 * requests.
 *
 * This will initialise the main configuration data, including the
 * performanceProfile, drift, difference ...
 *
 * @param cf nginx config.
 * @return ngx_int_t nginx conf status.
 */
static ngx_int_t
ngx_http_51D_post_conf(ngx_conf_t *cf)
{
	ngx_http_handler_pt *h;
	ngx_http_core_main_conf_t *cmcf;
	ngx_http_51D_main_conf_t *fdmcf;
	ngx_atomic_int_t tagOffset;
	ngx_str_t resourceManagerName;
	size_t size;

	cmcf = ngx_http_conf_get_module_main_conf(cf, ngx_http_core_module);
	fdmcf = ngx_http_conf_get_module_main_conf(cf, ngx_http_51D_module);

	// set a handler at rewrite phase to perform matching
	h = ngx_array_push(&cmcf->phases[NGX_HTTP_REWRITE_PHASE].handlers);
	if (h == NULL) {
		ngx_conf_log_error(
			NGX_LOG_ERR,
			cf,
			0,
			"51Degrees failed to get a handler entry.");
		return NGX_ERROR;
	}

	*h = ngx_http_51D_handler;

	// set a handler at post read and server rewrite phases to take out the
	// headers that came with the request and that the module sets. NGINX runs
	// the handlers of a phase from the last one added, and its own modules add
	// theirs before a module built with it or loaded.
	static const ngx_uint_t phases[] = {
		NGX_HTTP_POST_READ_PHASE, NGX_HTTP_SERVER_REWRITE_PHASE };
	ngx_uint_t i;
	for (i = 0; i < sizeof(phases) / sizeof(phases[0]); i++) {
		h = ngx_array_push(&cmcf->phases[phases[i]].handlers);
		if (h == NULL) {
			ngx_conf_log_error(
				NGX_LOG_ERR,
				cf,
				0,
				"51Degrees failed to get a handler entry.");
			return NGX_ERROR;
		}

		*h = ngx_http_51D_sent_headers_handler;
	}

	// set handler for response header and body
	ngx_http_next_header_filter = ngx_http_top_header_filter;
	ngx_http_top_header_filter = ngx_http_51D_header_filter;
	ngx_http_next_body_filter = ngx_http_top_body_filter;
	ngx_http_top_body_filter = ngx_http_51D_body_filter;

	// Set the default value separator if necessary.
	if ((int)fdmcf->valueSeparator.len <= 0) {
		fdmcf->valueSeparator.data = FIFTYONE_DEGREES_VALUE_SEPARATOR;
		fdmcf->valueSeparator.len = ngx_strlen(fdmcf->valueSeparator.data);
	}

	// Check if data file if necessary.
	if ((int)fdmcf->dataFile.len <= 0) {
		ngx_conf_log_error(
			NGX_LOG_NOTICE,
			cf,
			0,
			"51Degrees no data file was set.");
		ngx_log_error(
			NGX_LOG_INFO,
			cf->cycle->log,
			0,
			"51D_file_path was not set. No resource was loaded.");
		return NGX_OK;
	}

	// nginx -s only sends a signal to the running master, which reads the
	// data file itself, so this process neither reads it nor needs memory.
	if (ngx_process == NGX_PROCESS_SIGNALLER) {
		return NGX_OK;
	}

	// Initialise the shared memory zone for the resource manager.
	resourceManagerName.data = (u_char *) "51Degrees Shared Resource Manager";
	resourceManagerName.len = ngx_strlen(resourceManagerName.data);
	// By increasing the tag each time, the shared memory zone won't be reused.
	// Thus, during a reload, the old allocated resources in the shared memory
	// will be freed automatically.
	tagOffset = ngx_atomic_fetch_add(&ngx_http_51D_shm_tag, (ngx_atomic_int_t)1);

	// Need to get the size of memory that the resource manager will occupy.
	ConfigHash config = get_config_hash(fdmcf);
	PropertiesRequired properties = get_properties_hash(fdmcf);

	EXCEPTION_CREATE
	size = fiftyoneDegreesHashSizeManagerFromFile(
		&config,
		&properties,
		(const char *)fdmcf->dataFile.data,
		exception);
	if (EXCEPTION_CHECK(REQ_PROP_NOT_PRESENT) &&
		fdmcf->signatureNamed &&
		fdmcf->dataPropertyNamed == 0) {
		// The data file has none of the properties named, but the signature
		// headers give every one of them. So this is the same as naming no
		// property of the data file, which initialises them all.
		fdmcf->properties[0] = '\0';
		properties = get_properties_hash(fdmcf);
		EXCEPTION_CLEAR
		size = fiftyoneDegreesHashSizeManagerFromFile(
			&config,
			&properties,
			(const char *)fdmcf->dataFile.data,
			exception);
	}
	// The size is compared as a size_t, because a data set of 2 GB or more
	// does not fit an int.
	if (size == 0 || EXCEPTION_FAILED) {
		// If there was a problem, throw an error.
		return report_status(
			cf->cycle->log,
			exception->status,
			(const char *)fdmcf->dataFile.data);
	}
	// Add the size of the resource manager and worker count
	size += sizeof(ResourceManager) + sizeof(ngx_atomic_t);

	// The data is held in shared memory where each object is required
	// to be power of 2 and minimum of 8 bytes. Non-conforming value
	// will be rounded up. Thus, adjust the size to cope with cases
	// where allocated size is rounded up.
	size *= FIFTYONE_DEGREES_MEMORY_ADJUSTMENT;

	// The zone is kept with this configuration, as NGINX can still reject
	// the configuration and free the zone. init_module moves the module to it.
	fdmcf->shmZone =
		ngx_shared_memory_add(
			cf,
			&resourceManagerName,
			size,
			&ngx_http_51D_module + tagOffset);
	if (fdmcf->shmZone == NULL) {
		// The reason has already been logged by ngx_shared_memory_add.
		return NGX_ERROR;
	}
	fdmcf->shmZone->init = ngx_http_51D_init_shm_resource_manager;
	return NGX_OK;
}

/**
 * Initialises the match config so no headers and body are set.
 * @param matchConf to initialise.
 */
static void
ngx_http_51D_init_match_conf(ngx_http_51D_match_conf_t *matchConf)
{
    matchConf->multiMask = 0;
	matchConf->setHeaders = NGX_CONF_UNSET_UINT;
	matchConf->headerCount = 0;
	matchConf->header = NULL;
	matchConf->body = NULL;
}

/**
 * Create main config. Allocates memory to the configuration and initialises
 * config options to -1 (unset).
 * @param cf nginx config.
 * @return Pointer to module main config.
 */
static void *
ngx_http_51D_create_main_conf(ngx_conf_t *cf)
{
	ngx_http_51D_main_conf_t *conf;
	ngx_core_conf_t *ccf =
		(ngx_core_conf_t *)ngx_get_conf(cf->cycle->conf_ctx, ngx_core_module);

    conf = ngx_pcalloc(cf->pool, sizeof(ngx_http_51D_main_conf_t));
    if (conf == NULL) {
        return NULL;
    }

	// Initialise default value of main configuration
	// Enum field requires to be ngx_uint_t -1 as default
	conf->performanceProfile = NGX_CONF_UNSET_UINT;
	conf->drift = NGX_CONF_UNSET_UINT;
	conf->difference = NGX_CONF_UNSET_UINT;
	conf->maxConcurrency = ccf->worker_processes;
	conf->allowUnmatched = NGX_CONF_UNSET_UINT;
	conf->usePerformanceGraph = NGX_CONF_UNSET_UINT;
	conf->usePredictiveGraph = NGX_CONF_UNSET_UINT;

	// Init others
	memset(conf->properties, 0, FIFTYONE_DEGREES_MAX_PROPS_STRING);
    conf->dataFile = (ngx_str_t)ngx_null_string;
	conf->results = NULL;
	memset(conf->valueString, 0, FIFTYONE_DEGREES_MAX_STRING);
	conf->resourceManager = NULL;
	conf->setRespHeaderCount = 0;
	conf->setRespHeader = NULL;
	conf->valueSeparator = (ngx_str_t)ngx_null_string;
	conf->respHeadersEnabled = 0;
	conf->signatureClockSkew = NGX_CONF_UNSET;
	conf->signatureMaxLifetime = NGX_CONF_UNSET;
	conf->signatureOlderAgent = NGX_CONF_UNSET;
	conf->signatureNamed = 0;
	conf->dataPropertyNamed = 0;
		
	ngx_http_51D_init_match_conf(&conf->matchConf);
    return conf;
}

/**
 * Initialise main config. Gives each Web Bot Auth setting that no directive
 * set the C library's default, and makes the answers for a request with no
 * signature headers and for one whose headers there is no memory to read,
 * which are the same for every such request.
 * @param cf nginx config.
 * @param conf the module main config.
 * @return char* nginx conf status.
 */
static char *
ngx_http_51D_init_main_conf(ngx_conf_t *cf, void *conf)
{
	ngx_http_51D_main_conf_t *fdmcf = conf;
	const fiftyoneDegreesWebBotAuthOptions *defaults =
		&fiftyoneDegreesWebBotAuthDefaultOptions;
	fiftyoneDegreesWebBotAuthRequest request;

	ngx_conf_init_value(
		fdmcf->signatureClockSkew, (time_t)defaults->clockSkewSeconds);
	ngx_conf_init_value(
		fdmcf->signatureMaxLifetime, (time_t)defaults->maxLifetimeSeconds);
	ngx_conf_init_value(
		fdmcf->signatureOlderAgent, defaults->allowOlderSignatureAgent);
	fdmcf->signatureOptions.clockSkewSeconds = fdmcf->signatureClockSkew;
	fdmcf->signatureOptions.maxLifetimeSeconds = fdmcf->signatureMaxLifetime;
	fdmcf->signatureOptions.allowOlderSignatureAgent =
		fdmcf->signatureOlderAgent != 0;

	EXCEPTION_CREATE
	ngx_memzero(&request, sizeof(request));
	fiftyoneDegreesWebBotAuthEvaluate(
		&request,
		&fdmcf->signatureOptions,
		0,
		&fdmcf->noSignature,
		exception);
	if (EXCEPTION_FAILED) {
		report_status(
			cf->cycle->log,
			exception->status,
			(const char *)fdmcf->dataFile.data);
		return NGX_CONF_ERROR;
	}

	// The same answer the C library gives where it runs out of memory itself.
	fiftyoneDegreesWebBotAuthResult *noMemory = &fdmcf->noMemory;
	*noMemory = fdmcf->noSignature;
	noMemory->reason =
		FIFTYONE_DEGREES_WEB_BOT_AUTH_REASON_DIRECTORY_UNAVAILABLE;
	noMemory->status =
		fiftyoneDegreesWebBotAuthReasonGetStatus(noMemory->reason);
	noMemory->agent.noValue = noMemory->keyId.noValue =
		noMemory->algorithm.noValue = noMemory->nonce.noValue =
		noMemory->created.noValue = noMemory->expires.noValue =
		FIFTYONE_DEGREES_WEB_BOT_AUTH_NO_VALUE_NOT_CARRIED;
	return NGX_CONF_OK;
}

/**
 * Check a clock skew a directive has just set. NGINX has already refused a
 * negative one and one it cannot read.
 * @param cf nginx config.
 * @param post not used.
 * @param data the period, as a time_t in seconds.
 * @return NGX_CONF_OK, or the message NGINX prints after the directive's
 * name, and before the file and line, when it stops.
 */
static char *
ngx_http_51D_check_clock_skew(ngx_conf_t *cf, void *post, void *data)
{
	fiftyoneDegreesWebBotAuthOptions options =
		fiftyoneDegreesWebBotAuthDefaultOptions;
	options.clockSkewSeconds = *(time_t *)data;
	return fiftyoneDegreesWebBotAuthOptionsCheck(&options) ?
		NGX_CONF_OK : NGX_HTTP_51D_PERIOD_MESSAGE;
}

/**
 * Check a longest lifetime a directive has just set, as
 * ngx_http_51D_check_clock_skew does a clock skew.
 * @param cf nginx config.
 * @param post not used.
 * @param data the period, as a time_t in seconds.
 * @return NGX_CONF_OK, or the message NGINX prints.
 */
static char *
ngx_http_51D_check_max_lifetime(ngx_conf_t *cf, void *post, void *data)
{
	fiftyoneDegreesWebBotAuthOptions options =
		fiftyoneDegreesWebBotAuthDefaultOptions;
	options.maxLifetimeSeconds = *(time_t *)data;
	return fiftyoneDegreesWebBotAuthOptionsCheck(&options) ?
		NGX_CONF_OK : NGX_HTTP_51D_PERIOD_MESSAGE;
}

/**
 * Create location config. Allocates memory to the configuration.
 * @param cf nginx config.
 * @return Pointer to module location config.
 */
static void *
ngx_http_51D_create_loc_conf(ngx_conf_t *cf)
{
	ngx_http_51D_loc_conf_t *conf;

    conf = ngx_pcalloc(cf->pool, sizeof(ngx_http_51D_loc_conf_t));
    if (conf == NULL) {
        return NULL;
    }
    ngx_http_51D_init_match_conf(&conf->matchConf);
	return conf;
}

/**
 * Create server config. Allocates memory to the configuration.
 * @param cf nginx config.
 * @return Pointer to the server config.
 */
static void *
ngx_http_51D_create_srv_conf(ngx_conf_t *cf)
{
	ngx_http_51D_srv_conf_t *conf;

	conf = ngx_palloc(cf->pool, sizeof(ngx_http_51D_srv_conf_t));
	if (conf == NULL) {
		return NULL;
	}
	ngx_http_51D_init_match_conf(&conf->matchConf);
	conf->headerNames = NULL;
	return conf;
}

/**
 * Merge location config. Either gets the value of count that is set, or sets
 * to the default of 0.
 */
static char *
ngx_http_51D_merge_loc_conf(ngx_conf_t *cf, void *parent, void *child)
{
	ngx_http_51D_loc_conf_t  *prev = parent;
	ngx_http_51D_loc_conf_t  *conf = child;

	ngx_conf_merge_uint_value(
		conf->matchConf.headerCount, prev->matchConf.headerCount, 0);

	ngx_conf_merge_uint_value(
		conf->matchConf.setHeaders, prev->matchConf.setHeaders, NGX_CONF_UNSET_UINT);

	return NGX_CONF_OK;
}

/**
 * Merge server config. Either gets the value of count that is set, or sets
 * to the default of 0. Adds the names of the headers that the main config's
 * directives set to the server's own.
 */
static char *
ngx_http_51D_merge_srv_conf(ngx_conf_t *cf, void *parent, void *child)
{
	ngx_http_51D_srv_conf_t  *prev = parent;
	ngx_http_51D_srv_conf_t  *conf = child;
	ngx_str_t *names;

	if (conf->headerNames == NULL) {
		conf->headerNames = prev->headerNames;
	}
	else if (prev->headerNames != NULL) {
		// A name in both is kept twice, as each set of directives has its own.
		names = ngx_array_push_n(conf->headerNames, prev->headerNames->nelts);
		if (names == NULL) {
			report_insufficient_memory_status(cf->log);
			return NGX_CONF_ERROR;
		}
		ngx_memcpy(
			names,
			prev->headerNames->elts,
			prev->headerNames->nelts * sizeof(ngx_str_t));
	}

	ngx_conf_merge_uint_value(
		conf->matchConf.headerCount, prev->matchConf.headerCount, 0);

	ngx_conf_merge_uint_value(
		conf->matchConf.setHeaders, prev->matchConf.setHeaders, NGX_CONF_UNSET_UINT);

	return NGX_CONF_OK;
}

/**
 * Shared memory alloc function. Replaces fiftyoneDegreesMalloc to store
 * the data set in the shared memory zone.
 * @param __size the size of memory to allocate.
 * @return void* a pointer to the allocated memory.
 */
void *ngx_http_51D_shm_alloc(size_t __size)
{
	void *ptr = NULL;
	ngx_slab_pool_t *shpool;
	shpool = (ngx_slab_pool_t *) ngx_http_51D_shm_resource_manager->shm.addr;
	ptr = ngx_slab_alloc_locked(shpool, __size);
	ngx_log_debug2(
		NGX_LOG_DEBUG_ALL,
		ngx_cycle->log,
		0,
		"51Degrees shm alloc %d %p",
		__size,
		ptr);
	if (ptr == NULL) {
		ngx_log_error(
			NGX_LOG_ERR,
			ngx_cycle->log,
			0,
			"51Degrees shm failed to allocate memory, not enough shared memory.");
	}
	return ptr;
}

/**
 * Shared memory alloc aligned function. If the __size is not mulitple of
 * alignment, it will be round up.
 *
 * The method in Device Detection C is only used to allocate
 * InterlockDoubleWidth whose size is 64bit on 32_bit system and 128 bit on
 * 64_bit system.
 *
 * The double width Interlock exchange requires allocated memory to be aligned
 * to work. Nginx shared memory does not provide a mechanism to perform memory
 * aligned allocation. However, without such API, normal ngx_slab_alloc should
 * still be sufficient because of the way that shared memory is allocated and
 * managed in Nginx.
 *
 * The shared memory is allocated by mmap() which will always map on page-aligned
 * address. The shared memory is then managed by ngx_slab_pool_t type which
 * divides all shared zone into pages. Each page is used for allocating objects
 * of the same size. Each ngx_slab_alloc require the specified size to be power
 * of 2 and has minimum size of 8 bytes (64_bit). Nonconforming values are rounded
 * up. Thus shared memory object will always be aligned on 64 bit boundary at least.
 * Since the alignment of InterlockDoubleWidth object is at 32 bit on 32_bit system
 * and 64 bit on 64 bit system, it will fit nicely on shared memory layout and is
 * aligned properly.
 *
 * P/s: How virtual memory address maintains alignment with physical memory address?
 * It is because virtual memory address is combination of pages whose size is power
 * of 2 (512 to 8192 with 4096 is typical), so when being mapped on physical memory
 * the alignment will always be maintained. Additionally natural alignment of 32 bit
 * system is 32 bit (*16=512) and 64 (*8=512) for 64 bit system, so when combined
 * with strict minimum memory size of 8 bytes in Nginx shared memory slab model, the
 * double width alignment will be preserved.
 *
 * @param alignment of the requested memory block
 * @param __size to be allocated
 * @return pointer to the allocated memory
 */
void *ngx_http_51D_shm_alloc_aligned(int alignment, size_t __size) {
	size_t actualAllocSize =
		__size % alignment ? (__size / alignment + 1) * alignment : __size;
	return ngx_http_51D_shm_alloc(actualAllocSize);
}

/**
 * Shared memory free function. Replaces fiftyoneDegreesFree to free pointers
 * to the shared memory zone.
 * @param __ptr pointer to the memory to be freed.
 */
void ngx_http_51D_shm_free(void *__ptr)
{
	ngx_slab_pool_t *shpool;
	shpool = (ngx_slab_pool_t *) ngx_http_51D_shm_resource_manager->shm.addr;
	if ((u_char *) __ptr < shpool->start || (u_char *) __ptr > shpool->end) {
		// The memory is not in the shared memory pool, so free with standard
		// free function.
		ngx_log_debug1(
			NGX_LOG_DEBUG_ALL,
			ngx_cycle->log,
			0,
			"51Degrees shm free (non shared) %p",
			__ptr);
		free(__ptr);
	}
	else {
		ngx_log_debug1(
			NGX_LOG_DEBUG_ALL,
			ngx_cycle->log,
			0,
			"51Degrees shm free %p",
			__ptr);
		ngx_slab_free_locked(shpool, __ptr);
	}
}

/**
 * Init resource manager memory zone. Allocates space for the resource manager
 * in the shared memory zone.
 * @param shm_zone the shared memory zone.
 * @param data if the zone has been carried over from a reload, this is the
 *        old data.
 * @return ngx_int_t nginx conf status.
 */
static ngx_int_t
ngx_http_51D_init_shm_resource_manager(ngx_shm_zone_t *shm_zone, void *data)
{
	ngx_slab_pool_t *shpool;
	ResourceManager *resourceManager;
	shpool = (ngx_slab_pool_t *) shm_zone->shm.addr;

	// Allocate space for the resource manager.
	resourceManager = 
		(ResourceManager *)ngx_slab_alloc(shpool, sizeof(ResourceManager));

	// Set the resource manager as the shared data for this zone.
	shm_zone->data = resourceManager;
	if (resourceManager == NULL) {
		ngx_log_error(
			NGX_LOG_ERR,
			shm_zone->shm.log,
			0,
			"51Degrees shared memory could not be allocated.");
		return NGX_ERROR;
	}
	ngx_log_debug1(
		NGX_LOG_DEBUG_ALL,
		shm_zone->shm.log,
		0,
		"51Degrees initialised shared memory with size %d.",
		shm_zone->shm.size);
	
	return NGX_OK;
}

/**
 * Init module function. Initialises the resrouce manager with the given
 * initialisation parameters. Throws an error if the resource manager could
 * not be initialised.
 * @param cycle the current nginx cycle.
 * @return ngx_int_t nginx conf status.
 */
static ngx_int_t
ngx_http_51D_init_module(ngx_cycle_t *cycle)
{
	ngx_http_51D_main_conf_t *fdmcf;
	ngx_slab_pool_t *shpool;
	StatusCode status;

	// Get module main config.
	fdmcf = ngx_http_cycle_get_module_main_conf(cycle, ngx_http_51D_module);

	// This runs only once NGINX has committed to this configuration, so the
	// module moves to its zone here, or to none where it has no data file or
	// no http block.
	ngx_http_51D_shm_resource_manager =
		fdmcf == NULL || fdmcf->dataFile.len == 0 ? NULL : fdmcf->shmZone;
	if (ngx_http_51D_shm_resource_manager == NULL) {
		return NGX_OK;
	}
	fdmcf->resourceManager =
		(ResourceManager *)ngx_http_51D_shm_resource_manager->data;

	shpool = (ngx_slab_pool_t *)ngx_http_51D_shm_resource_manager->shm.addr;

	// Set the memory allocation function to use the shared memory zone.
	Malloc = ngx_http_51D_shm_alloc;
	Free = ngx_http_51D_shm_free;
	MallocAligned = ngx_http_51D_shm_alloc_aligned;
	FreeAligned = ngx_http_51D_shm_free;

	// Initialise the resource manager.
	ngx_shmtx_lock(&shpool->mutex);
	ngx_http_51D_worker_count =
		(ngx_atomic_t *)ngx_http_51D_shm_alloc(sizeof(ngx_atomic_t));
	if (ngx_http_51D_worker_count == NULL) {
		status = INSUFFICIENT_MEMORY;
	}
	else {
		ngx_atomic_cmp_set(ngx_http_51D_worker_count, 0, 0);

		// Need to determine the ConfigHash at this point
		ConfigHash config = get_config_hash(fdmcf);
		PropertiesRequired properties = get_properties_hash(fdmcf);

		EXCEPTION_CREATE;
		status = HashInitManagerFromFile(
			fdmcf->resourceManager,
			&config,
			&properties,
			(const char *)fdmcf->dataFile.data,
			exception
		);
		if (status == SUCCESS && EXCEPTION_FAILED) {
			status = exception->status;
		}
	}
	// Release lock
	ngx_shmtx_unlock(&shpool->mutex);

	// Reset the malloc and free functions as nothing else should be allocated
	// in the shared memory zone.
	Malloc = MemoryStandardMalloc;
	Free = MemoryStandardFree;
	MallocAligned = MemoryStandardMallocAligned;
	FreeAligned = MemoryStandardFreeAligned;

	if (status != SUCCESS) {
		return report_status(
			cycle->log,
			status,
			(const char *)fdmcf->dataFile.data);
	}

	return NGX_OK;
}

/**
 * Performance profile map, to map user specified string with corresponding
 * profile.
 */
static ngx_conf_enum_t ngx_http_51D_performance_profiles[] = {
	{ ngx_string("IN_MEMORY"), ngx_http_51D_profile_in_memory },
	{ ngx_string("HIGH_PERFORMANCE"), ngx_http_51D_profile_high_performance },
	{ ngx_string("LOW_MEMORY"), ngx_http_51D_profile_low_memory },
	{ ngx_string("BALANCED"), ngx_http_51D_profile_balanced },
	{ ngx_string("BALANCED_TEMP"), ngx_http_51D_profile_balanced_temp },
	{ ngx_string("DEFAULT"), ngx_http_51D_profile_balanced },
	{ ngx_null_string, 0 }
};

/**
 * The check of each Web Bot Auth period, made when its directive is read.
 */
static ngx_conf_post_t ngx_http_51D_clock_skew_post = {
	ngx_http_51D_check_clock_skew
};
static ngx_conf_post_t ngx_http_51D_max_lifetime_post = {
	ngx_http_51D_check_max_lifetime
};

/**
 * Definitions of functions which can be called from the config file.
 * --51D_match_single takes two string arguments, the name of the header
 * to be set and a comma separated list of properties to be returned. The thrid
 * argument is optional to specify the query argument to be used over the
 * default User-Agent. Is called within main, server and location block.
 * Enables User-Agent matching. Deprecated in favor of 51D_match_ua.
 * --51D_match_ua takes two string arguments, the name of the header
 * to be set and a comma separated list of properties to be returned. The thrid
 * argument is optional to specify the query argument to be used over the
 * default User-Agent. Is called within main, server and location block.
 * Enables User-Agent matching.
 * --51D_match_all takes two string arguments, the name of the header to
 * be set and a comma separated list of properties to be returned. Is
 * called within main, server and location block. Enables multiple http header
 * matching.
 * --51D_get_javascript_single takes one string argument, the Javascript
 * property to be returned. The second argument is optional to specify the
 * query argument to be used over the User-Agent header. Is only called within
 * the location block. This enables User-Agent matching to obtain the required
 * Javascript property.
 * --51D_get_javascript_all takes one string argument, the Javascript property
 * to be returned. Is only called within the location block. This enables 
 * multiple http header matching.
 * --51D_performance_profile takes one enum argument, the performance profile
 * to set. Values can be "IN_MEMORY", "HIGH_PERFORMANCE", "LOW_MEMORY",
 * "BALANCED", "BALANCED_TEMP", "DEFAULT". Currently only "IN_MEMORY" is
 * supported.
 * --51D_drift takes one integer argument, the drift value to set
 * --51D_difference takes one integer argument, the difference value to set
 * --51D_max_concurrency takes one integer argument, the maximum number of
 * concurrency that the engine can be run with. In this case, it will be
 * the number of worker processes.
 * --51D_allow_unmatched takes one enum argument, which specifies whether
 * unmatched result is allowed or not. This enum represents a boolean
 * value. This is to be consistent with other integration such as Varnish.
 * The values can be "on" or "off".
 * --51D_use_performance_graph takes one enum argument, which specifies
 * whether performance graph should be used. This enum represents a boolean
 * value.  DEPRECATED: has no effect and will be removed in future versions.
 * --51D_use_predictive_graph takes one enum argument, which specifies
 * whether predictive graph should be used. This enum represents a boolean
 * value. DEPRECATED: has no effect and will be removed in the future versions.
 * --51D_file_path takes one string argument, the path to a
 * 51Degrees data file. Is called within server block.
 * --51D_value_separator takes one string argument, the separator of the
 * values being returned.
 * --51D_web_bot_auth_clock_skew takes one time argument, the tolerance on the
 * created and expires times of a Web Bot Auth signature.
 * --51D_web_bot_auth_max_lifetime takes one time argument, the longest time
 * from created to expires, or 0 for no limit.
 * --51D_web_bot_auth_older_signature_agent takes one enum argument, "on" or
 * "off", which specifies whether a Signature-Agent header that is one quoted
 * string, as earlier drafts had it, is read.
 */
static ngx_command_t  ngx_http_51D_commands[] = {

	{ ngx_string("51D_match_single"),
	NGX_HTTP_LOC_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_loc,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_single"),
	NGX_HTTP_SRV_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_srv,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_single"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_main,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_ua"),
	NGX_HTTP_LOC_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_loc,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_ua"),
	NGX_HTTP_SRV_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_srv,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_ua"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_main,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_ua_client_hints"),
	NGX_HTTP_LOC_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_loc,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_ua_client_hints"),
	NGX_HTTP_SRV_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_srv,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_ua_client_hints"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE23,
	ngx_http_51D_set_main,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_all"),
	NGX_HTTP_LOC_CONF|NGX_CONF_TAKE2,
	ngx_http_51D_set_loc,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_all"),
	NGX_HTTP_SRV_CONF|NGX_CONF_TAKE2,
	ngx_http_51D_set_srv,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_match_all"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE2,
	ngx_http_51D_set_main,
	NGX_HTTP_LOC_CONF_OFFSET,
    0,
	NULL },

	{ ngx_string("51D_get_javascript_single"),
	NGX_HTTP_LOC_CONF|NGX_CONF_TAKE12,
	ngx_http_51D_set_loc_cdn,
	NGX_HTTP_LOC_CONF_OFFSET,
	0,
	NULL },

	{ ngx_string("51D_get_javascript_all"),
	NGX_HTTP_LOC_CONF|NGX_CONF_TAKE1,
	ngx_http_51D_set_loc_cdn,
	NGX_HTTP_LOC_CONF_OFFSET,
	0,
	NULL },

	{ ngx_string("51D_set_resp_headers"),
	NGX_HTTP_LOC_CONF|NGX_CONF_TAKE1,
	ngx_http_51D_set_loc_resp,
	NGX_HTTP_LOC_CONF_OFFSET,
	0,
	NULL },

	{ ngx_string("51D_set_resp_headers"),
	NGX_HTTP_SRV_CONF|NGX_CONF_TAKE1,
	ngx_http_51D_set_srv_resp,
	NGX_HTTP_LOC_CONF_OFFSET,
	0,
	NULL },

	{ ngx_string("51D_set_resp_headers"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_http_51D_set_main_resp,
	NGX_HTTP_LOC_CONF_OFFSET,
	0,
	NULL },

	{ ngx_string("51D_performance_profile"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_enum_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, performanceProfile),
	&ngx_http_51D_performance_profiles },

	{ ngx_string("51D_drift"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_num_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, drift),
	NULL },

	{ ngx_string("51D_difference"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_num_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, difference),
	NULL },

	{ ngx_string("51D_allow_unmatched"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_flag_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, allowUnmatched),
	NULL },

	{ ngx_string("51D_use_performance_graph"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_flag_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, usePerformanceGraph),
	NULL },

	{ ngx_string("51D_use_predictive_graph"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_flag_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, usePredictiveGraph),
	NULL },

	{ ngx_string("51D_file_path"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_str_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, dataFile),
	NULL },

	{ ngx_string("51D_value_separator"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_str_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, valueSeparator),
	NULL },

	{ ngx_string("51D_web_bot_auth_clock_skew"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_sec_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, signatureClockSkew),
	&ngx_http_51D_clock_skew_post },

	{ ngx_string("51D_web_bot_auth_max_lifetime"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_sec_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, signatureMaxLifetime),
	&ngx_http_51D_max_lifetime_post },

	{ ngx_string("51D_web_bot_auth_older_signature_agent"),
	NGX_HTTP_MAIN_CONF|NGX_CONF_TAKE1,
	ngx_conf_set_flag_slot,
	NGX_HTTP_MAIN_CONF_OFFSET,
	offsetof(ngx_http_51D_main_conf_t, signatureOlderAgent),
	NULL },

	ngx_null_command
};

/**
 * Module context. Sets the configuration functions.
 */
static ngx_http_module_t ngx_http_51D_module_ctx = {
	NULL,                          /* preconfiguration */
	ngx_http_51D_post_conf,        /* postconfiguration */

	ngx_http_51D_create_main_conf, /* create main configuration */
	ngx_http_51D_init_main_conf,   /* init main configuration */

	ngx_http_51D_create_srv_conf,  /* create server configuration */
	ngx_http_51D_merge_srv_conf,   /* merge server configuration */

	ngx_http_51D_create_loc_conf,  /* create location configuration */
	ngx_http_51D_merge_loc_conf,   /* merge location configuration */
};

/**
 * Skip the component name in the header and return the pointer
 * to the response header name.
 * @param headerName name of the SetHeader property, starting from
 * the component part.
 * @return a pointer to the header name to set.
 */
static const char *skipComponentName(const char *headerName) {
	// Skip the first uppercase character.
	headerName++;
	while (headerName[0] >= 'a' && headerName[0] <= 'z') {
		headerName++;
	}
	return headerName;
}

/**
 * Get the header index of a given header name in the list of
 * detected headers.
 * @param headerNames list of detected headers.
 * @param headerName a header name to search for.
 * @param respHeaderCount the number of detected headers.
 * @return index of the input header. -1 if not found.
 */
static ngx_int_t getRespHeaderIndex(
	ngx_str_t *headerNames,
	const char *headerName,
	ngx_uint_t respHeaderCount) {
	ngx_uint_t i;
	for (i = 0; i < respHeaderCount; i++) {
		if (ngx_strcmp(headerNames[i].data,
			headerName) == 0) {
			return i;
		}
	}
	return -1;
}

/**
 * Find a header name in a header to set linked list.
 * @param respHeader pointer to the first element in a list
 * @param headerName a header to search for.
 * @return pointer to the element that match. NULL if not found.
 */
static ngx_http_51D_data_to_set *getRespHeader(
	ngx_http_51D_data_to_set *respHeader,
	const char *headerName) {
	ngx_http_51D_data_to_set *header = respHeader;
	while (header != NULL) {
		if (ngx_strcmp(headerName, header->headerName.data) == 0) {
			return header;
		}
		header = header->next;
	}
	return NULL;
}

/**
 * Initialise the array of response headers to set.
 * @param cycle pointer to the current cycle.
 * @param fdmcf pointer to the 51Degrees main config object.
 * @param dataSet pointer to the 51Degrees Hash dataset.
 * @return status.
 */
static ngx_int_t
initRespHeaders(
	ngx_cycle_t *cycle,
	ngx_http_51D_main_conf_t *fdmcf,
	DataSetHash *dataSet) {
	ngx_http_51D_data_to_set **respHeaderPtr;
	ngx_uint_t i, respHeaderCount = 0;
	ngx_int_t headerIndex;
	const char *propertyName, *headerName;

	ngx_str_t *headerNames = (ngx_str_t *)ngx_palloc(
		cycle->pool, dataSet->b.b.available->count * sizeof(ngx_str_t));
	if (headerNames == NULL) {
		report_insufficient_memory_status(cycle->log);
		return NGX_ERROR;
	}

	ngx_uint_t *propertyCounts = (ngx_uint_t *)ngx_pcalloc(
		cycle->pool, dataSet->b.b.available->count * sizeof(ngx_uint_t));
	if (propertyCounts == NULL) {
		report_insufficient_memory_status(cycle->log);
		return NGX_ERROR;
	}

	// Count the set header properties
	for (i = 0; i <  dataSet->b.b.available->count; i++) {
		propertyName = STRING(dataSet->b.b.available->items[i].name.data.ptr);
		if (ngx_strncmp(
			FIFTYONE_DEGREES_SET_HEADER_PREFIX,
			propertyName,
			ngx_strlen(FIFTYONE_DEGREES_SET_HEADER_PREFIX)) == 0) {
			headerName = skipComponentName(
				propertyName + ngx_strlen(FIFTYONE_DEGREES_SET_HEADER_PREFIX));
			if ((headerIndex =
				getRespHeaderIndex(headerNames, headerName, respHeaderCount)) < 0) {
				headerNames[respHeaderCount].len = ngx_strlen(headerName);
				headerNames[respHeaderCount].data =
					(u_char *)ngx_palloc(cycle->pool, headerNames[respHeaderCount].len + 1);
				if (headerNames[respHeaderCount].data == NULL) {
					report_insufficient_memory_status(cycle->log);
					return NGX_ERROR;
				}

				ngx_memcpy(headerNames[respHeaderCount].data, headerName, headerNames[respHeaderCount].len + 1);
				headerIndex = respHeaderCount;
				respHeaderCount++;
			}
			propertyCounts[headerIndex]++;
		}
	}

	// Allocate some space for the response headers to set.
	if (respHeaderCount > 0) {

		fdmcf->setRespHeaderCount = respHeaderCount;

		// Set the header names
		respHeaderPtr = &fdmcf->setRespHeader;
		for (i = 0; i < respHeaderCount; i++) {
			*respHeaderPtr = (ngx_http_51D_data_to_set *)ngx_palloc(
				cycle->pool, sizeof(ngx_http_51D_data_to_set));
			if (*respHeaderPtr == NULL) {
				report_insufficient_memory_status(cycle->log);
				return NGX_ERROR;
			}

			// The headers are set from a match of all the evidence, as a web
			// integration supplies all of it.
			(*respHeaderPtr)->multi = ngx_http_51D_multi_mode_mask_all_evidence;
	
			// This doesn't need to be allocated in separate memmory
			// as it won't be freed from available properties.
			(*respHeaderPtr)->headerName = headerNames[i];
			(*respHeaderPtr)->lowerHeaderName.data =
				(u_char *)ngx_palloc(
					cycle->pool, 
					headerNames[i].len + 1);
			if ((*respHeaderPtr)->lowerHeaderName.data == NULL) {
				report_insufficient_memory_status(cycle->log);
				return NGX_ERROR;
			}
			
			ngx_strlow(
				(*respHeaderPtr)->lowerHeaderName.data,
				(*respHeaderPtr)->headerName.data,
				(*respHeaderPtr)->headerName.len);
			(*respHeaderPtr)->lowerHeaderName.len = (*respHeaderPtr)->headerName.len;

			// Set to zero so we know where we are while filling.
			(*respHeaderPtr)->propertyCount = 0;
			(*respHeaderPtr)->property =
				(ngx_str_t **)ngx_palloc(cycle->pool, propertyCounts[i] * sizeof(ngx_str_t *));
			if ((*respHeaderPtr)->property == NULL) {
				report_insufficient_memory_status(cycle->log);
				return NGX_ERROR;
			}
			(*respHeaderPtr)->variableName = (ngx_str_t)ngx_null_string;
			(*respHeaderPtr)->next = NULL;
			respHeaderPtr = &(*respHeaderPtr)->next;
		}

		// Fill the properties.
		ngx_http_51D_data_to_set *respHeader;
		for (i = 0;  i < dataSet->b.b.available->count; i++) {
			propertyName = STRING(dataSet->b.b.available->items[i].name.data.ptr);
			if (ngx_strncmp(
				FIFTYONE_DEGREES_SET_HEADER_PREFIX,
				propertyName,
				ngx_strlen(FIFTYONE_DEGREES_SET_HEADER_PREFIX)) == 0) {
				headerName = skipComponentName(
					propertyName + ngx_strlen(FIFTYONE_DEGREES_SET_HEADER_PREFIX));
				respHeader = getRespHeader(fdmcf->setRespHeader, headerName);
				respHeader->property[respHeader->propertyCount] =
					(ngx_str_t *)ngx_palloc(cycle->pool, sizeof(ngx_str_t));
				if (respHeader->property[respHeader->propertyCount] == NULL) {
					report_insufficient_memory_status(cycle->log);
					return NGX_ERROR;
				}

				// Add the property to the response header list
				size_t len = ngx_strlen(propertyName);
				respHeader->property[respHeader->propertyCount]->len = len;
				respHeader->property[respHeader->propertyCount]->data = 
					(u_char *)ngx_palloc(cycle->pool, len + 1);
				if (respHeader->property[respHeader->propertyCount]->data == NULL) {
					report_insufficient_memory_status(cycle->log);
					return NGX_ERROR;
				}

				ngx_memcpy(respHeader->property[respHeader->propertyCount]->data,
					propertyName, len + 1);
				respHeader->propertyCount++;
			}
		}
	}
	return NGX_OK;
}

/**
 * Init process function. Creates a result set from the shared resource
 * manager.
 * This result set is local to the process.
 * Here is where the ResultsHash will be initialised.
 * @param cycle the current nginx cycle.
 * @return ngx_int_t nginx status.
 */
static ngx_int_t
ngx_http_51D_init_process(ngx_cycle_t *cycle)
{
	ngx_int_t status;
	ngx_http_51D_main_conf_t *fdmcf;

	if (ngx_http_51D_shm_resource_manager == NULL) {
		return NGX_OK;
	}
	fdmcf = ngx_http_cycle_get_module_main_conf(cycle, ngx_http_51D_module);
	DataSetHash *dataSet = (DataSetHash *)DataSetGet(fdmcf->resourceManager);
	// One override value more than the data file's overridable properties,
	// for IsCrawler where a request carries a Web Bot Auth signature.
	ngx_uint_t overridesCount =
		(dataSet->b.b.overridable != NULL ?
			dataSet->b.b.overridable->count : 0) + 1;
	
	// There can only be one result per unique header, so the max number of results
	// is the number of unique headers.
	fdmcf->results = ResultsHashCreate(
		fdmcf->resourceManager,
		overridesCount);
	if (fdmcf->results == NULL) {
		DataSetRelease((DataSetBase *)dataSet);
		return report_insufficient_memory_status(cycle->log);
	}

	// Initialise the response headers array.
	status = initRespHeaders(cycle, fdmcf, dataSet);

	// Release the dataset
	DataSetRelease((DataSetBase *)dataSet);

	// The results hold a reference to the data set of their own, which a
	// worker that does not start must give back, or the data set is never
	// freed.
	if (status != NGX_OK) {
		ResultsHashFree(fdmcf->results);
		fdmcf->results = NULL;
		return status;
	}

	// Increment the workers which are using the dataset.
	ngx_atomic_fetch_add(ngx_http_51D_worker_count, 1);
	return NGX_OK;
}

/**
 * Exit process function. Frees the results set that was created on process
 * init.
 * @param cycle the current nginx cycle.
 */
void
ngx_http_51D_exit_process(ngx_cycle_t *cycle)
{
	ngx_http_51D_main_conf_t *fdmcf;

	if (ngx_http_51D_shm_resource_manager == NULL) {
		return;
	}

	fdmcf = ngx_http_cycle_get_module_main_conf(cycle, ngx_http_51D_module);

	ResultsHashFree(fdmcf->results);

	// Decrement the worker count. Try 5 times if not succeed.
	ngx_uint_t i;
	for (
		i = 5;
		i > 0 && ngx_atomic_fetch_add(ngx_http_51D_worker_count, -1) != 1;
		i--) {}
}

/**
 * Exit master process. Frees resource created for the 51Degrees module.
 * @param cycle the current nginx cycle.
 */
void
ngx_http_51D_exit_master(ngx_cycle_t *cycle)
{
	ngx_slab_pool_t *shpool;
	ResourceManager *resourceManager;
	if (ngx_http_51D_shm_resource_manager == NULL) {
		return;
	}

	resourceManager =
		(ResourceManager *)ngx_http_51D_shm_resource_manager->data;
	shpool = (ngx_slab_pool_t *)ngx_http_51D_shm_resource_manager->shm.addr;

	// Lock the shared memory and free any memory allocated for the module
	ngx_shmtx_lock(&shpool->mutex);
	if (*ngx_http_51D_worker_count > 0) {
		ngx_log_error(
			NGX_LOG_WARN,
			cycle->log,
			0,
			"51Degrees not all child processes has terminated at master process termination");
	}

	// All child process should have already been terminated at this point.
	// Also once the master has terminated, any running worker process should
	// not be of any use so proceed to free the resource.
	Free = ngx_http_51D_shm_free;
	FreeAligned = ngx_http_51D_shm_free;
	ResourceManagerFree(resourceManager);
	Free = MemoryStandardFree; 
	FreeAligned = MemoryStandardFreeAligned;
	ngx_http_51D_shm_free((void *)resourceManager);
	ngx_http_51D_shm_free((void *)ngx_http_51D_worker_count);
	ngx_shmtx_unlock(&shpool->mutex);
}

/**
 * Module definition. Set the module context, commands, type and init function.
 */
ngx_module_t ngx_http_51D_module = {
	NGX_MODULE_V1,
	&ngx_http_51D_module_ctx,      /* module context */
	ngx_http_51D_commands,         /* module directives */
	NGX_HTTP_MODULE,               /* module type */
	NULL,                          /* init master */
	ngx_http_51D_init_module,      /* init module */
	ngx_http_51D_init_process,     /* init process */
	NULL,                          /* init thread */
	NULL,                          /* exit thread */
	ngx_http_51D_exit_process,     /* exit process */
	ngx_http_51D_exit_master,      /* exit master */
	NGX_MODULE_V1_PADDING
};

/**
 * Search headers function. Searched request headers for the name supplied.
 * Used when matching multiple http headers to find important headers.
 * See:
 * https://www.nginx.com/resources/wiki/start/topics/examples/headers_management
 */
static ngx_table_elt_t *
search_headers_in(ngx_http_request_t *r, u_char *name, size_t len) {
    ngx_list_part_t            *part;
    ngx_table_elt_t            *h;
    ngx_uint_t                  i;

    part = &r->headers_in.headers.part;
    h = part->elts;

    for (i = 0; /* void */ ; i++) {
        if (i >= part->nelts) {
            if (part->next == NULL) {
                break;
            }

            part = part->next;
            h = part->elts;
            i = 0;
        }

        if (len != h[i].key.len || ngx_strcasecmp(name, h[i].key.data) != 0) {
            continue;
        }

        return &h[i];
    }

    return NULL;
}

/**
 * Add value function. Appends a string to a list separated by the
 * delimiter specified with 51D_valueSeparator, or a comma by default.
 * Values which do not fit in the remaining space are truncated.
 * @param delimiter to split values with.
 * @param val the string to add to dst.
 * @param dst the string to append the val to.
 * @param length the space remaining in dst, including the null terminator.
 */
static void add_value(char *delimiter, char *val, char *dst, size_t length)
{
	// Reserve the byte for the null terminator written by strncat.
	if (length == 0) {
		return;
	}
	length--;

	// If the buffer already contains characters, append the delimiter.
	if (dst[0] != '\0') {
		size_t delimiterLength = strlen(delimiter);
		if (delimiterLength > length) {
			return;
		}
		strncat(dst, delimiter, length);
		length -= delimiterLength;
	}

	// Append the value.
	strncat(dst, val, length);
}

/**
 * Check if a property being requested is a meta data property.
 * @param val the string value.
 */
static bool is_metadata(const char *val) {
	return StringCompare(val, "Iterations") == 0 ||
		StringCompare(val, "Drift") == 0 ||
		StringCompare(val, "Difference") == 0 ||
		StringCompare(val, "Method") == 0 ||
		StringCompare(val, "UserAgents") == 0 ||
		StringCompare(val, "MatchedNodes") == 0 ||
		StringCompare(val, "DeviceId") == 0;
}

/**
 * Create an empty ngx string from the http request pool.
 * @param r pointer to a http request
 * @return pointer to an empty ngx string
 */
static ngx_str_t* empty_string(ngx_http_request_t *r) {
	ngx_str_t *str = (ngx_str_t*)ngx_palloc(r->pool, sizeof(ngx_str_t));
	if (str == NULL) {
		report_insufficient_memory_status(r->connection->log);
		return NULL;
	}

	str->len = 0;
	str->data = (u_char *)ngx_palloc(r->pool, 1);
	if (str->data == NULL) {
		report_insufficient_memory_status(r->connection->log);
		return NULL;
	}

	str->data[0] = '\0';
	return str;
}

/**
 * Copy a string, which NGINX holds as a pointer and a length with no
 * terminator, into a terminated string from the request pool. The C library
 * reads a value to its terminator, so a value taken from a cookie or a header
 * is copied before it becomes evidence.
 * @param r pointer to a http request
 * @param value the string to copy
 * @return the terminated copy, or NULL if memory could not be allocated
 */
static const char *terminated_copy(ngx_http_request_t *r, ngx_str_t *value) {
	u_char *copy = (u_char *)ngx_pnalloc(r->pool, value->len + 1);
	if (copy == NULL) {
		report_insufficient_memory_status(r->connection->log);
		return NULL;
	}
	if (value->len > 0) {
		ngx_memcpy(copy, value->data, value->len);
	}
	copy[value->len] = '\0';
	return (const char *)copy;
}

/**
 * Search and get the evidence from the query string.
 * @param r the nginx http request
 * @param variableName the variable name to search for
 * @return the evidence
 */
static ngx_str_t *
get_evidence_from_query_string_base(ngx_http_request_t *r, ngx_str_t *variableName) {
	u_char *src, *dst;
	ngx_uint_t variableNameHash;
	ngx_variable_value_t *variable;
	ngx_str_t *evidence;

	variableNameHash = ngx_hash_strlow(variableName->data,
		variableName->data,
		variableName->len);
	variable = ngx_http_get_variable(r, variableName, variableNameHash);
	if (variable != NULL &&
		variable->not_found == 0 &&
		(int)variable->len > 0) {
		evidence = (ngx_str_t *)ngx_palloc(r->pool, sizeof(ngx_str_t));
		if (evidence == NULL) {
			report_insufficient_memory_status(r->connection->log);
			return NULL;
		}

		evidence->data =
			(u_char *)ngx_palloc(
				r->pool, sizeof(u_char) * (size_t)variable->len + 1);
		if (evidence->data == NULL) {
			report_insufficient_memory_status(r->connection->log);
			return NULL;
		}

		src = variable->data;
		dst = evidence->data;
		ngx_unescape_uri(&dst, &src, variable->len, 0);
		evidence->len = dst - evidence->data;
		evidence->data[evidence->len] = '\0';
	}
	else {
		evidence = empty_string(r);
	}
	return evidence;
}

/**
 * Search and get the evidence from the query string. If the variable does not
 * contains 'arg_' prefix, add it as this is required by nginx.
 * @param r the nginx http request
 * @param variableName the variable name to search for
 * @return the evidence
 */
static ngx_str_t *
get_evidence_from_query_string(ngx_http_request_t *r, ngx_str_t *variableName) {
	ngx_str_t queryVarName;

	// Check if the variable contains the prefix 'arg_' required for query
	// string arguments
	if (ngx_strstr((char *)variableName->data, "arg_") !=
			(char *)variableName->data) {
		queryVarName.len = ngx_strlen("arg_") + variableName->len;
		queryVarName.data = (u_char *)ngx_palloc(r->pool, queryVarName.len + 1);
		if (queryVarName.data == NULL) {
			report_insufficient_memory_status(r->connection->log);
			return NULL;
		}
		if (sprintf((char *)queryVarName.data,
			"arg_%s",
			variableName->data) < 0) {
			ngx_log_error(
				NGX_LOG_ERR,
				r->connection->log,
				0,
				"51Degrees failed to compose query argument string.");
			return NULL; 
		};
	}
	else {
		queryVarName = *variableName;
	}

	return get_evidence_from_query_string_base(r, &queryVarName);
}

/**
 * Check whether there is a cookie with the name supplied.
 * @param r pointer to a http request
 * @param s name of the cookie to look for
 * @param cookie pointer to an ngx_str_t to write the value to
 * @return true if the cookie was found
 */
static bool has_cookie_value(
	ngx_http_request_t *r,
	ngx_str_t *s,
	ngx_str_t *cookie) {
#if nginx_version >= 1029006
	// From NGINX 1.29.6 a Cookie header is split on semicolons by
	// ngx_http_parse_cookie_lines, where ngx_http_parse_multi_header_lines now
	// splits on commas only.
	return ngx_http_parse_cookie_lines(r, r->headers_in.cookie, s, cookie)
		!= NULL;
#elif nginx_version >= 1023002
	return ngx_http_parse_multi_header_lines(r, r->headers_in.cookie, s, cookie)
		!= NULL;
#else
	return ngx_http_parse_multi_header_lines(&r->headers_in.cookies, s, cookie)
		!= NGX_DECLINED;
#endif
}

/**
 * Add evidence required by the Hash device detection from cookie and query
 * string.
 * @param r pointer to a http request
 * @param results pointers to results hash instance
 * @param evidence pointer to the evidence collection
 * @param cookies pointer to the array of cookies
 */
static void
add_override_evidence_from_cookie_and_query(
	ngx_http_request_t *r,
	ResultsHash *results,
	EvidenceKeyValuePairArray *evidence) {
	ngx_uint_t i;
	ngx_str_t s, cookie;
	const char *cookieValue;
	OverrideProperty property;
	String *fdString;
	DataSetHash *dataSet =
		(DataSetHash *)results->b.b.dataSet;
	if (dataSet->b.b.overridable != NULL) {
		for (i = 0; i < dataSet->b.b.overridable->count; i++) {
			property = dataSet->b.b.overridable->items[i];
			fdString = (String *)property.available->name.data.ptr;
			s.len = fdString->size - 1;
			if (dataSet->b.b.overridable->prefix) {
				s.len += ngx_strlen("51D_");
				s.data = (u_char *)ngx_palloc(r->pool, s.len + 1);
				if (s.data == NULL) {
					report_insufficient_memory_status(r->connection->log);
					break;
				}

				if (sprintf((char *)s.data, "51D_%s", &fdString->value) < 0) {
					ngx_log_error(
						NGX_LOG_ERR,
						r->connection->log,
						0,
						"51Degrees failed to compose evidence key string.");
					break;
				}
			}
			else {
				s.data = (u_char *)&fdString->value;
			}

			// Find evidence in cookie. NGINX gives the value as a pointer
			// and a length, with no terminator.
			if (has_cookie_value(r, &s, &cookie) == true) {
				cookieValue = terminated_copy(r, &cookie);
				if (cookieValue == NULL) {
					break;
				}
				EvidenceAddString(
					evidence,
					FIFTYONE_DEGREES_EVIDENCE_COOKIE,
					(const char *)s.data,
					cookieValue);
			}

			// Find evidence in query string
			ngx_str_t *queryEvidence = get_evidence_from_query_string(r, &s);
			if (queryEvidence != NULL && queryEvidence->len > 0) {
				EvidenceAddString(
					evidence,
					FIFTYONE_DEGREES_EVIDENCE_QUERY,
					(const char *)s.data,
					(const char *)queryEvidence->data);
			}
		}
	}
}

/**
 * Get a header line's value without the spaces and tabs around it, which
 * RFC 9110 section 5.5 says are not part of a field value. NGINX removes
 * the spaces but keeps a tab.
 * @param line the header line's value.
 * @param trimmed the value without the spaces and tabs around it.
 */
static void trim_header_value(ngx_str_t *line, ngx_str_t *trimmed) {
	u_char *start = line->data, *end = line->data + line->len;
	while (start < end && (*start == ' ' || *start == '\t')) {
		start++;
	}
	while (end > start && (*(end - 1) == ' ' || *(end - 1) == '\t')) {
		end--;
	}
	trimmed->data = start;
	trimmed->len = (size_t)(end - start);
}

/**
 * A place in a request's list of headers.
 */
typedef struct {
	ngx_list_part_t *part; /**< The part of the list being read. */
	ngx_uint_t index; /**< The next header in the part. */
} ngx_http_51D_header_place_t;

/**
 * Get the next line of a request header.
 * @param place where to read from, moved past the line.
 * @param name the header name, matched without regard to case.
 * @param nameLength the number of characters in the name.
 * @param line set to the line's value without the spaces and tabs around it.
 * @return true where there is such a line.
 */
static bool next_header_line(
	ngx_http_51D_header_place_t *place,
	const char *name,
	size_t nameLength,
	ngx_str_t *line) {
	ngx_table_elt_t *h;
	while (place->part != NULL) {
		if (place->index >= place->part->nelts) {
			place->part = place->part->next;
			place->index = 0;
			continue;
		}
		h = (ngx_table_elt_t *)place->part->elts + place->index++;
		if (h->key.len == nameLength &&
			ngx_strncasecmp(h->key.data, (u_char *)name, nameLength) == 0) {
			trim_header_value(&h->value, line);
			return true;
		}
	}
	return false;
}

/**
 * Get the value of a request header. The lines of a header sent on more than
 * one are one value, joined with a comma and a space in the order they came,
 * as RFC 9110 section 5.3 says. Each line is taken without the spaces and tabs
 * around it. An empty line keeps its comma, as section 5.2 says, and a value
 * with a leading, trailing, or double comma can't be read, by RFC 9651 section
 * 4.2.2.
 * @param r the HTTP request.
 * @param name the header name, matched without regard to case.
 * @param field set to the value, which is part of the request's header or from
 * its pool. Its text is NULL where the request has no such header, or has one
 * line of it with no value, as RFC 9651 section 3.2 gives an empty Dictionary
 * no header at all.
 * @return NGX_OK, or NGX_ERROR where memory could not be allocated, which is
 * logged.
 */
static ngx_int_t get_header_lines(
	ngx_http_request_t *r,
	const char *name,
	fiftyoneDegreesWebBotAuthField *field) {
	const ngx_http_51D_header_place_t first = {
		&r->headers_in.headers.part, 0 };
	ngx_http_51D_header_place_t place = first;
	const size_t nameLength = ngx_strlen(name);
	ngx_str_t line;
	size_t length = 0;
	ngx_uint_t lines = 0;
	u_char *p;

	// Measure the lines. Nearly every header has one, which needs no copy.
	while (next_header_line(&place, name, nameLength, &line)) {
		length += line.len + (lines > 0 ? 2 : 0);
		lines++;
		if (lines == 1) {
			field->text = (const char *)line.data;
		}
	}
	field->length = length;
	if (length == 0) {
		field->text = NULL;
	}
	if (lines <= 1) {
		return NGX_OK;
	}

	p = (u_char *)ngx_pnalloc(r->pool, length);
	if (p == NULL) {
		return report_insufficient_memory_status(r->connection->log);
	}
	field->text = (const char *)p;
	place = first;
	for (lines = 0;
		next_header_line(&place, name, nameLength, &line);
		lines++) {
		if (lines > 0) {
			*p++ = ',';
			*p++ = ' ';
		}
		p = ngx_cpymem(p, line.data, line.len);
	}
	return NGX_OK;
}

/**
 * Get the parts of the request line that a signature can cover, byte for byte
 * as they arrived. NGINX's own method, path and arguments are not used,
 * because a rewrite, a redirect inside NGINX or an error page changes them.
 * @param r the HTTP request.
 * @param request to set the method, path and query of.
 */
static void get_request_line(
	ngx_http_request_t *r,
	fiftyoneDegreesWebBotAuthRequest *request) {
	u_char *start = r->request_line.data;
	u_char *end = start + r->request_line.len;
	u_char *mark = ngx_strlchr(start, end, ' ');
	if (mark != NULL) {
		request->method.text = (const char *)start;
		request->method.length = (size_t)(mark - start);
	}

	start = r->unparsed_uri.data;
	end = start + r->unparsed_uri.len;
	mark = ngx_strlchr(start, end, '?');
	request->path.text = (const char *)start;
	request->path.length = (size_t)((mark != NULL ? mark : end) - start);
	// A request with no query has an empty one, as the Pipeline
	// specification's server.request-query is.
	request->query.text = (const char *)(mark != NULL ? mark + 1 : end);
	request->query.length = mark != NULL ? (size_t)(end - mark - 1) : 0;
}

/**
 * Get the host and the scheme the request arrived with. Where the request
 * target has a host, being an absolute one or the :authority of HTTP/2 and
 * HTTP/3, that is the host and the Host header is not used, as RFC 9421
 * section 2.2.3 and RFC 9112 section 3.2.2 say. The scheme is that of the
 * connection to this server, and never one a forwarded header gives.
 * @param r the HTTP request.
 * @param request to set the host and protocol of.
 */
static void get_host_and_protocol(
	ngx_http_request_t *r,
	fiftyoneDegreesWebBotAuthRequest *request) {
	static const char http[] = "http";
	static const char https[] = "https";
	u_char *end;
	if (r->host_start != NULL) {
		if (r->http_version >= NGX_HTTP_VERSION_20) {
			end = r->host_end;
		}
		else {
			// Whether host_end is before or after a port depends on the
			// version of NGINX, so look for what ends the host and port.
			u_char *last = r->request_line.data + r->request_line.len;
			for (end = r->host_start;
				end < last && *end != '/' && *end != '?' && *end != ' ';
				end++) {
			}
		}
		request->host.text = (const char *)r->host_start;
		request->host.length = (size_t)(end - r->host_start);
	}
	else if (r->headers_in.host != NULL) {
		request->host.text = (const char *)r->headers_in.host->value.data;
		request->host.length = r->headers_in.host->value.len;
	}
#if (NGX_SSL || NGX_COMPAT)
	// A build with neither cannot tell, so the scheme is left absent.
	if (r->connection->ssl != NULL) {
		request->protocol.text = https;
		request->protocol.length = sizeof(https) - 1;
	}
	else {
		request->protocol.text = http;
		request->protocol.length = sizeof(http) - 1;
	}
#endif
}

/**
 * Get what the module holds for a request, making it where there is none.
 * @param r the HTTP request.
 * @return the context, or NULL where memory could not be allocated, which is
 * logged.
 */
static ngx_http_51D_ctx_t *get_ctx(ngx_http_request_t *r) {
	ngx_http_51D_ctx_t *ctx =
		ngx_http_get_module_ctx(r, ngx_http_51D_module);
	if (ctx == NULL) {
		ctx = ngx_pcalloc(r->pool, sizeof(ngx_http_51D_ctx_t));
		if (ctx == NULL) {
			report_insufficient_memory_status(r->connection->log);
			return NULL;
		}
		ngx_http_set_ctx(r, ctx, ngx_http_51D_module);
	}
	return ctx;
}

/**
 * Get the answer for a request whose signature headers there is no memory to
 * read, and say so in the debug log.
 * @param fdmcf module main config.
 * @param r the HTTP request.
 * @return the answer.
 */
static const fiftyoneDegreesWebBotAuthResult *get_no_memory_signature(
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_request_t *r) {
	ngx_log_debug2(
		NGX_LOG_DEBUG_HTTP,
		r->connection->log,
		0,
		"51Degrees had no memory to read the signature headers: %s, %s",
		fiftyoneDegreesWebBotAuthStatusGetText(fdmcf->noMemory.status),
		fiftyoneDegreesWebBotAuthReasonGetText(fdmcf->noMemory.reason));
	return &fdmcf->noMemory;
}

/**
 * Get what the request's headers say about its Web Bot Auth signature. The
 * headers are read once for a request, however many matches and properties
 * need the answer. NGINX clears the contexts of modules when it redirects a
 * request internally, such as to an error page, so they are read again after
 * that, with the same text. No signature is verified and no key directory is
 * fetched. Where memory runs out the answer is Unverified with the reason
 * DirectoryUnavailable, which is held too. Only where there is no memory to
 * hold an answer does the next match or property try again.
 * @param fdmcf module main config.
 * @param r the HTTP request.
 * @return the answer, which is never NULL.
 */
static const fiftyoneDegreesWebBotAuthResult *get_signature(
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_request_t *r) {
	fiftyoneDegreesWebBotAuthRequest request;
	ngx_http_51D_ctx_t *ctx;

	// A subrequest has the headers of the request it is made for.
	r = r->main;
	ctx = ngx_http_get_module_ctx(r, ngx_http_51D_module);
	if (ctx != NULL && ctx->signatureRead) {
		return &ctx->signature;
	}

	// Nearly every request has neither header, so look for them before
	// anything is allocated.
	if (search_headers_in(
			r,
			(u_char *)NGX_HTTP_51D_HEADER_SIGNATURE,
			ngx_strlen(NGX_HTTP_51D_HEADER_SIGNATURE)) == NULL &&
		search_headers_in(
			r,
			(u_char *)NGX_HTTP_51D_HEADER_SIGNATURE_INPUT,
			ngx_strlen(NGX_HTTP_51D_HEADER_SIGNATURE_INPUT)) == NULL) {
		return &fdmcf->noSignature;
	}

	ctx = get_ctx(r);
	if (ctx == NULL) {
		return get_no_memory_signature(fdmcf, r);
	}
	ngx_memzero(&request, sizeof(request));
	if (get_header_lines(
			r, NGX_HTTP_51D_HEADER_SIGNATURE, &request.signature) != NGX_OK ||
		get_header_lines(
			r,
			NGX_HTTP_51D_HEADER_SIGNATURE_INPUT,
			&request.signatureInput) != NGX_OK ||
		get_header_lines(
			r,
			NGX_HTTP_51D_HEADER_SIGNATURE_AGENT,
			&request.signatureAgent) != NGX_OK) {
		ctx->signature = *get_no_memory_signature(fdmcf, r);
		ctx->signatureRead = 1;
		return &ctx->signature;
	}
	if (request.signature.text == NULL && request.signatureInput.text == NULL) {
		// Those the request has are empty, so it is one with neither.
		ctx->signature = fdmcf->noSignature;
		ctx->signatureRead = 1;
		return &ctx->signature;
	}
	get_host_and_protocol(r, &request);
	get_request_line(r, &request);

	EXCEPTION_CREATE
	fiftyoneDegreesWebBotAuthEvaluate(
		&request,
		&fdmcf->signatureOptions,
		(int64_t)ngx_time(),
		&ctx->signature,
		exception);
	if (EXCEPTION_FAILED) {
		report_status(
			r->connection->log,
			exception->status,
			(const char *)fdmcf->dataFile.data);
	}
	ngx_log_debug2(
		NGX_LOG_DEBUG_HTTP,
		r->connection->log,
		0,
		"51Degrees read the signature headers: %s, %s",
		fiftyoneDegreesWebBotAuthStatusGetText(ctx->signature.status),
		fiftyoneDegreesWebBotAuthReasonGetText(ctx->signature.reason));
	ctx->signatureRead = 1;
	return &ctx->signature;
}

/**
 * Set IsCrawler to True in the results where the request carries a Web Bot
 * Auth signature, being a Signature and a Signature-Input header with a
 * signature tagged web-bot-auth, as section 5.2 of
 * draft-ietf-webbotauth-httpsig-protocol-01 has it. An agent that signs its
 * request says it is one, whatever its User-Agent says. The check reads the
 * headers and does not verify the signature. Other requests keep the value
 * device detection gave.
 * @param fdmcf module main config.
 * @param r the HTTP request.
 * @param results the results of the match just made for the request.
 */
static void set_is_crawler_from_signature(
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_request_t *r,
	ResultsHash *results) {
	const fiftyoneDegreesWebBotAuthResult *signature =
		get_signature(fdmcf, r);
	if (signature->carriesSignature == false) {
		return;
	}

	EXCEPTION_CREATE
	fiftyoneDegreesWebBotAuthSetIsCrawler(&results->b, exception);
	if (EXCEPTION_FAILED) {
		report_status(
			r->connection->log,
			exception->status,
			(const char *)fdmcf->dataFile.data);
	}
}

static int is_header_allowed_for_UA_UACH_mode(const char * const headerName) {
	// strip '\0' at the end
	static const size_t client_hint_prefix_length = sizeof(NGX_HTTP_51D_HEADER_PREFIX_CLIENT_HINT) - 1;
	static const size_t user_agent_length = sizeof(NGX_HTTP_51D_HEADER_USER_AGENT) - 1;

	// Unike standard `strncasecmp` from `string.h`, `ngx_strncasecmp` requires non-const pointers.
	// Therefore we must use explicit casts.
	return (!ngx_strncasecmp((u_char *)headerName, (u_char *)NGX_HTTP_51D_HEADER_PREFIX_CLIENT_HINT, client_hint_prefix_length)
			|| !ngx_strncasecmp((u_char *)headerName, (u_char *)NGX_HTTP_51D_HEADER_USER_AGENT, user_agent_length)
			) ? 1 : 0;
}

/**
 * Create an evidence array and added the evidence from the http request.
 * This should consider the evidence sent from cookies and query, since
 * overrides are required by customer.
 * This requires parsing the query string for the override values. For MVP
 * might consider the override from cookies only.
 * @param results the results to hold the return value of the detection
 * @param r the http request that contains the evidence
 * @param multiMode describes which headers to use for evidence.
 * @param userAgent a User-Agent to use in place of the User-Agent header, or
 * NULL or empty to use the header.
 * @return an array of evidence
 */
static EvidenceKeyValuePairArray *get_evidence(
	ResultsHash *results,
	ngx_http_request_t *r,
	ngx_http_51D_multi_header_mode multiMode,
	ngx_str_t *userAgent) {
	DataSetHash *dataSet =
		(DataSetHash *)results->b.b.dataSet;
	ngx_table_elt_t *searchResult;
	ngx_str_t *queryEvidence;
	// Calculate the size to allocate. 2 for overrides from cookies and query.
	// 2 from the header and query.
	size_t size = dataSet->b.b.uniqueHeaders->count * 2;
	if (dataSet->b.b.overridable != NULL) {
		size += dataSet->b.b.overridable->count * 2;
	}

	EvidenceKeyValuePairArray *evidence =
		EvidenceCreate(size);
	if (evidence != NULL) {
		// Create the evidence from the http headers
		ngx_uint_t i;
		for (i = 0; i < dataSet->b.b.uniqueHeaders->count; i++) {
			const char *headerName =
				dataSet->b.b.uniqueHeaders->items[i].name;

			// Note:
			// using strong mask EQUALITY check to ignore filter
			// in case `all_evidence` bit is also present.
			if ((multiMode == ngx_http_51D_multi_mode_mask_client_hints) 
				&& !is_header_allowed_for_UA_UACH_mode(headerName))
			{
				continue;
			}
			searchResult =
				search_headers_in(
					r, (u_char *)headerName, ngx_strlen(headerName));
			// A User-Agent the caller gives takes the place of the header's.
			// It goes in as a header, as a component with any query evidence
			// is matched from that alone, without the other headers.
			ngx_str_t *headerValue = NULL;
			if (userAgent != NULL && userAgent->len > 0 &&
				ngx_strcasecmp(
					(u_char *)headerName,
					(u_char *)NGX_HTTP_51D_HEADER_USER_AGENT) == 0) {
				headerValue = userAgent;
			}
			else if (searchResult) {
				headerValue = &searchResult->value;
			}
			if (headerValue != NULL) {
				const char *value = terminated_copy(r, headerValue);
				if (value == NULL) {
					return evidence;
				}
				EvidenceAddString(
					evidence,
					FIFTYONE_DEGREES_EVIDENCE_HTTP_HEADER_STRING,
					headerName,
					value);
			}

			// Find evidence in query string
			ngx_str_t ngxHeaderName;
			ngxHeaderName.len = ngx_strlen(headerName);
			ngxHeaderName.data =
				(u_char *)ngx_palloc(r->pool, ngxHeaderName.len + 1);
			if (ngxHeaderName.data == NULL) {
				report_insufficient_memory_status(r->connection->log);
				return evidence;
			}

			ngx_memcpy(ngxHeaderName.data, headerName, ngxHeaderName.len + 1);
			queryEvidence = get_evidence_from_query_string(r, &ngxHeaderName);
			if (queryEvidence != NULL && queryEvidence->len > 0) {
				EvidenceAddString(
					evidence,
					FIFTYONE_DEGREES_EVIDENCE_QUERY,
					headerName,
					(const char *)queryEvidence->data);	
			}
		}

		add_override_evidence_from_cookie_and_query(
			r, results, evidence);
	}
	else {
		report_insufficient_memory_status(r->connection->log);
	}

	return evidence;
}

/**
 * Get match function. Gets a match for either a single User-Agent or
 * all request headers.
 *
 * @param fdmcf module main config.
 * @param r the current HTTP request.
 * @param multi Bit mask: what headers to use.
 * @param userAgent the User-Agent for a match of a User-Agent alone, or for a
 * client hints match the User-Agent to use in place of the header's.
 * @return Nginx status code.
 */
static ngx_uint_t ngx_http_51D_get_match(
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_request_t *r,
	ngx_http_51D_multi_header_mode multi,
	ngx_str_t *userAgent)
{
	ResultsHash *results = fdmcf->results;

	// A worker uses these results for every request, so each detection starts
	// with no override values.
	fiftyoneDegreesOverrideValuesReset(results->b.b.overrides);

	EXCEPTION_CREATE
	// If single requested, match for single User-Agent.
	if (multi & ngx_http_51D_multi_mode_mask_ua_only)  {
		ResultsHashFromUserAgent(
			results,
			(const char *)userAgent->data,
			userAgent->len,
			exception);
		if (EXCEPTION_FAILED) {
			return report_status(
				r->connection->log,
				exception->status,
				(const char *)fdmcf->dataFile.data);
		}
		set_is_crawler_from_signature(fdmcf, r, results);
	}
	else if (multi & ngx_http_51D_multi_mode_mask_non_ua_only)
	{
		EvidenceKeyValuePairArray *evidence = get_evidence(
			results,
			r,
			multi,
			multi == ngx_http_51D_multi_mode_mask_client_hints ?
				userAgent : NULL);
		if (evidence != NULL) {
			ResultsHashFromEvidence(
				results,
				evidence,
				exception);
			EvidenceFree(evidence);
			if (EXCEPTION_FAILED) {
				return report_status(
					r->connection->log,
					exception->status,
					(const char *)fdmcf->dataFile.data);
			}
			set_is_crawler_from_signature(fdmcf, r, results);
		}
		else {
			return NGX_ERROR;
		}
	}
	return NGX_OK;
}

/**
 * Add the text for a property with no value. This is the one place that says
 * what a property with no value looks like.
 * @param r the current HTTP request.
 * @param dest where to write the text.
 * @param length the space at dest, including the null terminator.
 * @param propertyName the name of the property.
 * @param message why there is no value, which goes to the debug log, or NULL
 * where that is not known.
 * @return the number of characters in the text, or less than 0 on failure.
 */
static ngx_int_t add_no_value(
	ngx_http_request_t *r,
	char *dest,
	size_t length,
	const char *propertyName,
	const char *message) {
	if (message != NULL) {
		ngx_log_debug2(
			NGX_LOG_DEBUG_HTTP,
			r->connection->log,
			0,
			"51Degrees %s has no value: %s",
			propertyName,
			message);
	}
	return snprintf(
		dest, length, "%s", FIFTYONE_DEGREES_PROPERTY_NOT_AVAILABLE);
}

/**
 * Add the value of an AgentSignature property, which comes from the request's
 * headers and not from the data file.
 * @param fdmcf 51Degrees module main config.
 * @param r the current HTTP request.
 * @param dest where to write the text.
 * @param length the space at dest, including the null terminator.
 * @param property to add the value of.
 * @return the number of characters in the text, or less than 0 on failure.
 */
static ngx_int_t add_signature_value(
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_request_t *r,
	char *dest,
	size_t length,
	fiftyoneDegreesWebBotAuthProperty property) {
	const char *name = fiftyoneDegreesWebBotAuthGetPropertyName(property);
	const fiftyoneDegreesWebBotAuthResult *signature =
		get_signature(fdmcf, r);
	fiftyoneDegreesWebBotAuthNoValue noValue;
	bool hasValue;

	noValue = fiftyoneDegreesWebBotAuthGetNoValue(signature, property);
	if (noValue != FIFTYONE_DEGREES_WEB_BOT_AUTH_NO_VALUE_NONE) {
		return add_no_value(
			r,
			dest,
			length,
			name,
			fiftyoneDegreesWebBotAuthNoValueGetMessage(noValue));
	}
	return (ngx_int_t)fiftyoneDegreesWebBotAuthGetValueString(
		signature, property, dest, length, &hasValue);
}

/**
 * Get value function. Gets the requested value for the current match and
 * appends the value to the list of values separated by the delimiter specified
 * with 51D_valueSeparator. A property with no value adds
 * FIFTYONE_DEGREES_PROPERTY_NOT_AVAILABLE, so that there is a value for each
 * property requested.
 * @param fdmcf 51Degrees module main config.
 * @param r the current HTTP request.
 * @param values_string the string to append the returned value to.
 * @param requiredPropertyName the name of the property to get the value for.
 * @param length the size allocated to the values_string variable.
 * @return the number of characters the whole list needs, so what was appended
 * was cut short where this is not less than length.
 */
static size_t ngx_http_51D_get_value(
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_request_t *r,
	char *values_string,
	const char *requiredPropertyName,
	size_t length) {
	const size_t used = strlen(values_string);
	size_t remainingLength = length - used;
	ResultsHash *results = fdmcf->results;
	DataSetHash *dataSet =
		(DataSetHash *)results->b.b.dataSet;
	const char *valueDelimiter = (const char *)fdmcf->valueSeparator.data;
	ngx_int_t charsAdded = 0;
	char *dest = values_string + used;

	if (values_string[0] != '\0') {
		charsAdded = snprintf(dest, remainingLength, "%s", valueDelimiter);
		if (charsAdded >= 0 && charsAdded < (ngx_int_t)remainingLength) {
			remainingLength -= strlen(valueDelimiter);
			dest += strlen(valueDelimiter);
		}
	}

	if (charsAdded >= 0 && charsAdded < (ngx_int_t)remainingLength) {
		fiftyoneDegreesWebBotAuthProperty signatureProperty =
			fiftyoneDegreesWebBotAuthGetPropertyFromName(requiredPropertyName);
		EXCEPTION_CREATE
		// The match metrics are read from the result items, which the walk of
		// each component's graph sets. Unless the data set was created with
		// its properties named, a graph is walked only when a property of its
		// component is first read, so walk any graph not yet walked first.
		if (is_metadata(requiredPropertyName)) {
			ResultsEvaluateAll(&results->b.b, exception);
		}
		if (EXCEPTION_FAILED) {
			report_status(
				r->connection->log,
				exception->status,
				(const char *)fdmcf->dataFile.data);
			snprintf(dest, remainingLength, "%c", '\0');
			charsAdded = 0;
		}
		else if (signatureProperty !=
			FIFTYONE_DEGREES_WEB_BOT_AUTH_PROPERTY_UNKNOWN) {
			charsAdded = add_signature_value(
				fdmcf, r, dest, remainingLength, signatureProperty);
		}
		else if (StringCompare(
			requiredPropertyName, "Iterations") == 0) {
			charsAdded = snprintf(
				dest, remainingLength, "%d", results->items->iterations);
		}
		else if (StringCompare(
			requiredPropertyName, "Drift") == 0) {
			charsAdded =
				snprintf(dest, remainingLength, "%d", results->items->drift);
		}
		else if (StringCompare(
			requiredPropertyName, "Difference") == 0) {
			charsAdded = snprintf(
				dest, remainingLength, "%d", results->items->difference);
		}
		else if (StringCompare(
			requiredPropertyName, "Method") == 0) {
			const char *method;
			switch (results->items->method) {
				case FIFTYONE_DEGREES_HASH_MATCH_METHOD_PERFORMANCE:
					method = "PERFORMANCE";
					break;
				case FIFTYONE_DEGREES_HASH_MATCH_METHOD_COMBINED:
					method = "COMBINED";
					break;
				case FIFTYONE_DEGREES_HASH_MATCH_METHOD_PREDICTIVE:
					method = "PREDICTIVE";
					break;
				case FIFTYONE_DEGREES_HASH_MATCH_METHOD_NONE:
				default:
					method = "NONE";
					break;
			}
			charsAdded = snprintf(dest, remainingLength, "%s", method);
		}
		else if (StringCompare(
			requiredPropertyName, "UserAgents") == 0) {
			charsAdded = snprintf(
				dest, remainingLength, "%s", results->items->b.matchedUserAgent);
		}
		else if (StringCompare(
			requiredPropertyName, "MatchedNodes") == 0) {
			charsAdded = snprintf(
				dest, remainingLength, "%d", results->items->matchedNodes);
		}
		else if (StringCompare(
			requiredPropertyName, "DeviceId") == 0) {
			char deviceId[40];
			HashGetDeviceIdFromResults(
				results,
				deviceId,
				sizeof(deviceId),
				exception);
			if (EXCEPTION_FAILED) {
				report_status(
					r->connection->log,
					exception->status,
					(const char *)fdmcf->dataFile.data);
				snprintf(dest, remainingLength, "%c", '\0');
				charsAdded = 0;
			}
			else {
				charsAdded = snprintf(dest, remainingLength, "%s", deviceId);
			}
		}
		else {
			// A request with a Web Bot Auth signature has IsCrawler even
			// where the data file has no such property, as the Lite file
			// has not, at the index the C library gives for it.
			int requiredPropertyIndex =
				StringCompare(
					requiredPropertyName,
					FIFTYONE_DEGREES_WEB_BOT_AUTH_PROPERTY) == 0 ?
				fiftyoneDegreesWebBotAuthGetRequiredPropertyIndex(
					&results->b) :
				PropertiesGetRequiredPropertyIndexFromName(
					dataSet->b.b.available, requiredPropertyName);

			bool hasValues = ResultsHashGetHasValues(
				results,
				requiredPropertyIndex,
				exception);
			if (hasValues) {
				charsAdded = ResultsHashGetValuesString(
					results,
					requiredPropertyName,
					dest,
					remainingLength,
					"|",
					exception);
				if (EXCEPTION_FAILED) {
					report_status(
						r->connection->log,
						exception->status,
						(const char *)fdmcf->dataFile.data);
				}
			}
			else {
				charsAdded = add_no_value(
					r, dest, remainingLength, requiredPropertyName, NULL);
			}
		}
	}

	if (charsAdded < 0) {
		ngx_log_error(
			NGX_LOG_ERR,
			r->connection->log,
			0,
			"51Degrees failed to construct value string.");
		charsAdded = 0;
	}
	return (size_t)(dest - values_string) + (size_t)charsAdded;
}

/**
 * Append the value of a property to a list of values, as
 * ngx_http_51D_get_value does, and never cut short. A list that has no room
 * for the value moves to memory from the request's pool that has. That memory
 * is no larger than the list needs, so each property can move it again. The
 * most a directive takes is set by its number of properties and the length of
 * their values.
 * @param fdmcf 51Degrees module main config.
 * @param r the current HTTP request.
 * @param values the list, where len is the size of the memory at data. Both
 * change where the list moves.
 * @param propertyName the name of the property to append the value of.
 * @return NGX_OK, or NGX_ERROR where memory could not be allocated, which is
 * logged.
 */
static ngx_int_t append_value(
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_request_t *r,
	ngx_str_t *values,
	const char *propertyName) {
	const size_t used = ngx_strlen(values->data);
	size_t needed;
	u_char *larger;
	while ((needed = ngx_http_51D_get_value(
			fdmcf, r, (char *)values->data, propertyName, values->len)) >=
		values->len) {
		larger = ngx_pnalloc(r->pool, needed + 1);
		if (larger == NULL) {
			return report_insufficient_memory_status(r->connection->log);
		}
		ngx_memcpy(larger, values->data, used);
		larger[used] = '\0';
		values->data = larger;
		values->len = needed + 1;
	}
	return NGX_OK;
}

/**
 * Get the User-Agent for a single match. The variable the directive names
 * gives it if the variable has a value. Otherwise the request's User-Agent
 * header does, as a value from the query takes precedence over a header only
 * when there is one.
 * @param r the HTTP request.
 * @param data the directive, or NULL for the User-Agent header.
 * @return the User-Agent, which is empty if there is none, or NULL if memory
 * could not be allocated.
 */
static ngx_str_t*
ngx_http_51D_get_user_agent(
	ngx_http_request_t *r,
	ngx_http_51D_data_to_set *data)
{
	ngx_str_t *userAgent = NULL;
	if (data != NULL && (int)data->variableName.len > 0) {
		userAgent = get_evidence_from_query_string_base(r, &data->variableName);
		if (userAgent == NULL || userAgent->len > 0) {
			return userAgent;
		}
	}
	if (r->headers_in.user_agent != NULL) {
		return &r->headers_in.user_agent[0].value;
	}
	return userAgent != NULL ? userAgent : empty_string(r);
}

/**
 * Perform detection if required and returned an escaped value string
 * for the header to set.
 * @param r a ngx_http_request_t.
 * @param fdmcf a main config object.
 * @param header a header to construct value string for.
 * @param haveMatch whether a match has already been perfomed for the
 * input User-Agents.
 * @param userAgent a User-Agent string to perform the match on.
 * @ return an escaped value string. NULL if error occurred.
 */
u_char *getEscapedMatchedValueString(
	ngx_http_request_t *r,
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_51D_data_to_set *header,
	int haveMatch,
	ngx_str_t *userAgent) {
	ngx_str_t values = {
		FIFTYONE_DEGREES_MAX_STRING, (u_char *)fdmcf->valueString };
	memset(fdmcf->valueString, 0, FIFTYONE_DEGREES_MAX_STRING);

	// Get a match. If there are multiple instances of
	// 51D_match_single, 51D_match_ua, 51D_match_ua_client_hints or 51D_match_all, then don't get the
	// match if it has already been fetched.
	if (haveMatch == 0) {
		ngx_uint_t ngxCode = 
			ngx_http_51D_get_match(fdmcf, r, header->multi, userAgent);
		if (ngxCode != NGX_OK) {
			return NULL;
		}	
	}

	// For each property, set the value in value_string_array.
	int property_index;
	for (property_index = 0;
		property_index < (int)header->propertyCount;
		property_index++) {
		if (append_value(
			fdmcf,
			r,
			&values,
			(const char *)header->property[property_index]->data) != NGX_OK) {
			return NULL;
		}
	}

	// Escape characters which cannot be added in a header value, most
	// importantly '\n' and '\r'.
	size_t valueStringLength = ngx_strlen(values.data);
	size_t escapedChars =
		(size_t)ngx_escape_json(NULL, values.data, valueStringLength);
	u_char *escapedValueString =
		(u_char *)ngx_palloc(
			r->pool, (valueStringLength + escapedChars + 1) * sizeof(char));
	if (escapedValueString == NULL) {
		report_insufficient_memory_status(r->connection->log);
		return NULL;
	}
	ngx_escape_json(escapedValueString, values.data, valueStringLength);
	escapedValueString[valueStringLength + escapedChars] = '\0';

	return escapedValueString;
}

/**
 * Process a request and perform device detection based on the request info.
 * This should perform a detection using either a User-Agent or all request
 * header.
 * @param r the http request
 * @param fdmcf the main configuration of 51Degrees module
 * @param header the header name to set
 * @param h the list of headers to store the match result
 * @param matchIndex the index in the headers list to store the match values
 * @param haveMatch indicate of a match has already been performed for input
 * userAgent
 * @param userAgent the user agent to perform the match for
 * @return code to indicate the status of the operation.
 */
ngx_uint_t
process(ngx_http_request_t *r,
		ngx_http_51D_main_conf_t *fdmcf,
		ngx_http_51D_data_to_set *header,
		ngx_table_elt_t *h[],
		int matchIndex,
		int haveMatch,
		ngx_str_t *userAgent) {
	u_char *escapedValueString = getEscapedMatchedValueString(
		r, fdmcf, header, haveMatch, userAgent);
	if (escapedValueString == NULL) {
		return NGX_ERROR;
	}

	// For each property value pair, set a new header name and value.
	h[matchIndex] = ngx_list_push(&r->headers_in.headers);
	if (h[matchIndex] == NULL) {
		report_insufficient_memory_status(r->connection->log);
		return NGX_ERROR;
	}
	h[matchIndex]->key.data = (u_char *)header->headerName.data;
	h[matchIndex]->key.len = ngx_strlen(h[matchIndex]->key.data);
	h[matchIndex]->hash = ngx_hash_key(h[matchIndex]->key.data, h[matchIndex]->key.len);
	h[matchIndex]->value.data = escapedValueString;
	h[matchIndex]->value.len = ngx_strlen(h[matchIndex]->value.data);
	h[matchIndex]->lowcase_key = (u_char *)header->lowerHeaderName.data;
	return NGX_OK;
}

/**
 * Whether two header names give the same $http_ variable, which has the name
 * in lower case with an underscore for each hyphen.
 * @param a the first name.
 * @param b the second name.
 * @return true where they do.
 */
static bool is_same_variable(const ngx_str_t *a, const ngx_str_t *b) {
	size_t i;
	u_char ca, cb;
	if (a->len != b->len) {
		return false;
	}
	for (i = 0; i < a->len; i++) {
		ca = a->data[i] == '-' ? '_' : ngx_tolower(a->data[i]);
		cb = b->data[i] == '-' ? '_' : ngx_tolower(b->data[i]);
		if (ca != cb) {
			return false;
		}
	}
	return true;
}

/**
 * Whether a header came with the request and has the name of one that a match
 * directive sets. The pointer to the name in lower case is enough to know one
 * the module has set. It points into the configuration, to the name in this
 * list, and every directive of the server block that sets the header shares
 * it. The names NGINX reads are in memory of the request or connection, or in
 * NGINX itself, and a request keeps one configuration to its end.
 * @param names of the headers the directives set, in lower case.
 * @param header of the request.
 * @return true where it did.
 */
static bool is_sent_header(
	const ngx_array_t *names, const ngx_table_elt_t *header) {
	const ngx_str_t *name = names->elts;
	bool sent = false;
	ngx_uint_t i;
	for (i = 0; i < names->nelts; i++) {
		if (is_same_variable(&name[i], &header->key)) {
			if (header->lowcase_key == name[i].data) {
				return false;
			}
			sent = true;
		}
	}
	return sent;
}

/**
 * Take each header a match directive sets out of the headers the request came
 * with, so what is read from one is the module's own value, or nothing where
 * the module sets none. NGINX has no way to take an item out of a list, and
 * holds pointers to some of the items, so the others are copied to a new list.
 * That is done only where there is one to take out.
 * @param r the HTTP request.
 * @param names of the headers the directives set, in lower case.
 * @return NGX_OK, or NGX_ERROR where memory could not be allocated, which is
 * logged.
 */
static ngx_int_t remove_sent_headers(
	ngx_http_request_t *r, const ngx_array_t *names) {
	ngx_list_t *headers = &r->headers_in.headers;
	ngx_list_t kept;
	ngx_list_part_t *part;
	ngx_table_elt_t *h, *copy;
	ngx_uint_t i, total = 0;
	bool found = false;

	for (part = &headers->part; part != NULL; part = part->next) {
		h = part->elts;
		total += part->nelts;
		for (i = 0; found == false && i < part->nelts; i++) {
			found = is_sent_header(names, &h[i]);
		}
	}
	if (found == false) {
		return NGX_OK;
	}

	if (ngx_list_init(
		&kept, r->pool, total, sizeof(ngx_table_elt_t)) != NGX_OK) {
		return report_insufficient_memory_status(r->connection->log);
	}
	for (part = &headers->part; part != NULL; part = part->next) {
		h = part->elts;
		for (i = 0; i < part->nelts; i++) {
			if (is_sent_header(names, &h[i]) == false) {
				copy = ngx_list_push(&kept);
				if (copy == NULL) {
					return report_insufficient_memory_status(
						r->connection->log);
				}
				*copy = h[i];
			}
		}
	}
	// The first part of a list is in the list itself, and is the only one here.
	*headers = kept;
	headers->last = &headers->part;
	return NGX_OK;
}

/**
 * Module handler for the headers the request came with. Takes out each one
 * that a match directive anywhere in the request's server block, or in the
 * main config, sets. The location is not looked at, because a request can go
 * from one location to another.
 *
 * It runs in the post read phase, which is the first, because NGINX can keep
 * the value of a variable from when it is first read. An error page for a
 * request that NGINX refuses before that phase starts at the server rewrite
 * phase, or at the location where that is a named one. So it runs there too,
 * and as the module's other handler starts.
 *
 * @param r the HTTP request.
 * @return NGX_DECLINED for NGINX to go on, or a status for it to answer with.
 */
static ngx_int_t
ngx_http_51D_sent_headers_handler(ngx_http_request_t *r)
{
	ngx_http_51D_srv_conf_t *fdscf =
		ngx_http_get_module_srv_conf(r, ngx_http_51D_module);

	// A request that ends before its headers are read has no list of them.
	if (fdscf->headerNames == NULL || r->headers_in.headers.last == NULL) {
		return NGX_DECLINED;
	}

	// Where there is no memory for this, the request ends with status 500.
	return remove_sent_headers(r, fdscf->headerNames) == NGX_OK ?
		NGX_DECLINED : NGX_HTTP_INTERNAL_SERVER_ERROR;
}

/**
 * Module handler, gets a match using either the User-Agent or multiple http
 * headers, then sets properties as headers.
 *
 * This will call the 'process' method.
 *
 * @param r the HTTP request.
 * @return ngx_int_t nginx status.
 */
static ngx_int_t
ngx_http_51D_handler(ngx_http_request_t *r)
{
	ngx_http_51D_main_conf_t *fdmcf;
	ngx_http_51D_srv_conf_t *fdscf;
	ngx_http_51D_loc_conf_t *fdlcf;
	ngx_http_51D_match_conf_t *matchConf[FIFTYONE_DEGREES_CONFIG_LEVELS];
	ngx_uint_t matchIndex = 0, rawMulti, haveMatch;
	ngx_http_51D_data_to_set *currentHeader;
	int totalHeaderCount, matchConfIndex;
	ngx_str_t *userAgent, *nextUserAgent;

	// The User-Agent of the match the results hold, if that is a match of a
	// User-Agent alone made for this request.
	ngx_str_t *matchedUserAgent = NULL;

	ngx_int_t status = ngx_http_51D_sent_headers_handler(r);
	if (status != NGX_DECLINED) {
		return status;
	}

	if (r->main->internal ||
		ngx_http_51D_shm_resource_manager == NULL ||
		r->headers_in.headers.last == NULL) {
		return NGX_DECLINED;
	}
	r->main->internal = 1;

	// Get 51Degrees configs.
	fdlcf = ngx_http_get_module_loc_conf(r, ngx_http_51D_module);
	fdscf = ngx_http_get_module_srv_conf(r, ngx_http_51D_module);
	fdmcf = ngx_http_get_module_main_conf(r, ngx_http_51D_module);

	matchConf[0] = &fdlcf->matchConf;
	matchConf[1] = &fdscf->matchConf;
	matchConf[2] = &fdmcf->matchConf;

	totalHeaderCount = matchConf[0]->headerCount +
					   matchConf[1]->headerCount +
					   matchConf[2]->headerCount;

	// If no headers are specified in this location, tell nginx
	// this handler is done. This comes before the list of headers is
	// declared, because an array of variable length must not be empty.
	if ((int)totalHeaderCount == 0) {
		return NGX_DECLINED;
	}

	ngx_table_elt_t *h[totalHeaderCount];
	memset(h, 0, totalHeaderCount * sizeof(ngx_table_elt_t *));

	userAgent = ngx_http_51D_get_user_agent(r, NULL);

	// Look for single User-Agent matches, then multiple HTTP header
	// matches. Single and multi matches are done separately to reuse
	// a match instead of retrieving it multiple times. Start with
	// false (i.e. = 0) increase to true (i.e. = 1).
	for (rawMulti = ngx_http_51D_multi_mode_bit_ua_only;
		rawMulti < ngx_http_51D_multi_mode_bits_count;
		rawMulti++) {
		haveMatch = 0;

		// Go through the requested matches in location, server and
		// main configs.
		for (matchConfIndex = 0;
			matchConfIndex < FIFTYONE_DEGREES_CONFIG_LEVELS;
			matchConfIndex++) {
			// Loop over all match instances in the config.
			currentHeader = matchConf[matchConfIndex]->header;
			while (currentHeader != NULL) {
				// Process the match if it is the type we are looking for on
				// this pass.
				if ((currentHeader->multi & (1<<rawMulti)) &&
					(int)currentHeader->variableName.len <= 0 &&
					userAgent != NULL) {
					// A new match replaces the one the results hold.
					if (haveMatch == 0) {
						matchedUserAgent = NULL;
					}
					haveMatch = (process(r, fdmcf, currentHeader, h, matchIndex, haveMatch, userAgent) == NGX_OK);
					if (haveMatch &&
						rawMulti == ngx_http_51D_multi_mode_bit_ua_only) {
						matchedUserAgent = userAgent;
					}
					matchIndex++;
				}
				// Look at the next header.
				currentHeader = currentHeader->next;
			}
		}
	}

	// Perform the matches which use a User-Agent from a variable. The results
	// are only reused when they hold a match of the same User-Agent made for
	// this request.
	for (matchConfIndex = 0;
		matchConfIndex < FIFTYONE_DEGREES_CONFIG_LEVELS;
		matchConfIndex++) {
		currentHeader = matchConf[matchConfIndex]->header;
		while (currentHeader != NULL) {
			if ((currentHeader->multi & ngx_http_51D_multi_mode_mask_ua_only) &&
				(int)currentHeader->variableName.len > 0) {
				nextUserAgent = ngx_http_51D_get_user_agent(r, currentHeader);
				if (nextUserAgent != NULL) {
					if (matchedUserAgent != NULL &&
						matchedUserAgent->len == nextUserAgent->len &&
						ngx_strncmp(
							matchedUserAgent->data,
							nextUserAgent->data,
							nextUserAgent->len) == 0) {
						process(r, fdmcf, currentHeader, h, matchIndex, 1,
							matchedUserAgent);
					}
					else if (process(r, fdmcf, currentHeader, h, matchIndex, 0,
						nextUserAgent) == NGX_OK) {
						matchedUserAgent = nextUserAgent;
					}
					else {
						matchedUserAgent = NULL;
					}
					matchIndex++;
				}
			}
			currentHeader = currentHeader->next;
		}
	}

	// Perform the client hints matches with a User-Agent from a variable. A
	// variable with no value supplies no User-Agent, so the header's is used.
	// A match is only reused for the same value.
	ngx_str_t *hintsUserAgent = NULL;
	for (matchConfIndex = 0;
		matchConfIndex < FIFTYONE_DEGREES_CONFIG_LEVELS;
		matchConfIndex++) {
		currentHeader = matchConf[matchConfIndex]->header;
		while (currentHeader != NULL) {
			if ((currentHeader->multi &
					ngx_http_51D_multi_mode_mask_client_hints) &&
				(int)currentHeader->variableName.len > 0) {
				nextUserAgent = get_evidence_from_query_string_base(
					r, &currentHeader->variableName);
				if (nextUserAgent != NULL) {
					if (hintsUserAgent != NULL &&
						hintsUserAgent->len == nextUserAgent->len &&
						ngx_strncmp(
							hintsUserAgent->data,
							nextUserAgent->data,
							nextUserAgent->len) == 0) {
						process(r, fdmcf, currentHeader, h, matchIndex, 1,
							hintsUserAgent);
					}
					else if (process(r, fdmcf, currentHeader, h, matchIndex, 0,
						nextUserAgent) == NGX_OK) {
						hintsUserAgent = nextUserAgent;
					}
					else {
						hintsUserAgent = NULL;
					}
					matchIndex++;
				}
			}
			currentHeader = currentHeader->next;
		}
	}

	// Tell nginx to continue with other module handlers.
	return NGX_DECLINED;
}

/**
 * Find a header in the response header list.
 * @param r a ngx_http_request_t
 * @param headerName header name to find.
 * @return pointer to the header that match.
 */
static ngx_table_elt_t *findResponseHeader(ngx_http_request_t *r, ngx_str_t headerName) {
	ngx_list_part_t *part = &r->headers_out.headers.part;
	ngx_table_elt_t *header = part->elts;
	ngx_uint_t i;
	for (i = 0; /* void */; i++) {
		if (i >= part->nelts) {
			if (part->next == NULL) {
				break;
			}

			part = part->next;
			header = part->elts;
			i = 0;
		}

		if (header[i].hash == 0)  {
			continue;
		}

		if (header[i].key.len == headerName.len &&
			ngx_strcmp(header[i].key.data, headerName.data) == 0) {
			return &header[i];
		}
	}
	return NULL;
}

/**
 * Check whether a comma separated list holds a part.
 * @param list the list to search.
 * @param part the part to search for.
 * @param length the length of the part.
 * @return 1 if the list holds the part, otherwise 0.
 */
static ngx_uint_t hasPart(ngx_str_t *list, u_char *part, size_t length) {
	u_char *start, *next, *end = list->data + list->len;
	for (start = list->data; start < end; start = next + 1) {
		next = ngx_strlchr(start, end, ',');
		if (next == NULL) {
			next = end;
		}
		if ((size_t)(next - start) == length &&
			ngx_strncmp(start, part, length) == 0) {
			return 1;
		}
	}
	return 0;
}

/**
 * Get the value of a response header from its SetHeader properties, as the
 * Set Headers element of the Pipeline specification does. A property with no
 * value, or with the value Unknown, adds nothing. Each value is split at its
 * commas and each part is added once.
 * @param r the current HTTP request.
 * @param fdmcf 51Degrees module main config.
 * @param header the response header to get the value of.
 * @param value set to the value, which is empty if nothing was added.
 * @return NGX_OK, or NGX_ERROR if memory could not be allocated.
 */
static ngx_int_t getRespHeaderValue(
	ngx_http_request_t *r,
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_51D_data_to_set *header,
	ngx_str_t *value) {
	ResultsHash *results = fdmcf->results;
	DataSetHash *dataSet = (DataSetHash *)results->b.b.dataSet;
	u_char *data, *part, *partEnd, *next, *end;
	size_t length;
	ngx_uint_t i;
	int propertyIndex;

	value->len = 0;
	value->data = NULL;
	for (i = 0; i < header->propertyCount; i++) {
		EXCEPTION_CREATE
		propertyIndex = PropertiesGetRequiredPropertyIndexFromName(
			dataSet->b.b.available,
			(const char *)header->property[i]->data);
		if (propertyIndex < 0 ||
			ResultsHashGetHasValues(results, propertyIndex, exception) == false) {
			continue;
		}
		ResultsHashGetValuesStringByRequiredPropertyIndex(
			results,
			propertyIndex,
			fdmcf->valueString,
			FIFTYONE_DEGREES_MAX_STRING,
			",",
			exception);
		if (EXCEPTION_FAILED) {
			report_status(
				r->connection->log,
				exception->status,
				(const char *)fdmcf->dataFile.data);
			continue;
		}
		if (ngx_strcasecmp(
			(u_char *)fdmcf->valueString, (u_char *)"Unknown") == 0) {
			continue;
		}

		// The parts of the value and a comma before each can be at most one
		// character longer than the value.
		length = ngx_strlen(fdmcf->valueString);
		data = ngx_pnalloc(r->pool, value->len + length + 1);
		if (data == NULL) {
			return report_insufficient_memory_status(r->connection->log);
		}
		if (value->len > 0) {
			ngx_memcpy(data, value->data, value->len);
		}
		value->data = data;

		// Add each part without the white space around it. An empty part
		// would make the list invalid, so it is left out.
		end = (u_char *)fdmcf->valueString + length;
		for (part = (u_char *)fdmcf->valueString; part < end; part = next + 1) {
			next = ngx_strlchr(part, end, ',');
			if (next == NULL) {
				next = end;
			}
			partEnd = next;
			while (part < partEnd && (*part == ' ' || *part == '\t')) {
				part++;
			}
			while (partEnd > part &&
				(partEnd[-1] == ' ' || partEnd[-1] == '\t')) {
				partEnd--;
			}
			if (partEnd > part && hasPart(value, part, partEnd - part) == 0) {
				if (value->len > 0) {
					value->data[value->len++] = ',';
				}
				ngx_memcpy(value->data + value->len, part, partEnd - part);
				value->len += partEnd - part;
			}
		}
	}
	return NGX_OK;
}

/**
 * Add a response header from its SetHeader properties. If the response
 * already has the header then the value is added to the end of it, as the web
 * integration feature of the Pipeline specification describes, or replaces it
 * if it is empty. An empty value adds nothing, as an empty list is sent as no
 * header at all.
 * @param r the current HTTP request.
 * @param fdmcf 51Degrees module main config.
 * @param header the response header to add.
 * @return NGX_OK, or NGX_ERROR if memory could not be allocated.
 */
static ngx_int_t addRespHeader(
	ngx_http_request_t *r,
	ngx_http_51D_main_conf_t *fdmcf,
	ngx_http_51D_data_to_set *header) {
	ngx_table_elt_t *h;
	ngx_str_t value;
	size_t escapedChars;
	u_char *data, *end;

	if (getRespHeaderValue(r, fdmcf, header, &value) != NGX_OK) {
		return NGX_ERROR;
	}
	if (value.len == 0) {
		return NGX_OK;
	}

	// Escape characters which cannot be added in a header value, most
	// importantly '\n' and '\r'.
	escapedChars = (size_t)ngx_escape_json(NULL, value.data, value.len);
	if (escapedChars > 0) {
		data = ngx_pnalloc(r->pool, value.len + escapedChars);
		if (data == NULL) {
			return report_insufficient_memory_status(r->connection->log);
		}
		ngx_escape_json(data, value.data, value.len);
		value.data = data;
		value.len += escapedChars;
	}

	h = findResponseHeader(r, header->headerName);
	if (h == NULL) {
		h = ngx_list_push(&r->headers_out.headers);
		if (h == NULL) {
			return report_insufficient_memory_status(r->connection->log);
		}
		h->key = header->headerName;
		h->hash = ngx_hash_key(h->key.data, h->key.len);
		h->value = value;
		h->lowcase_key = header->lowerHeaderName.data;
#if nginx_version >= 1023000
		h->next = NULL;
#endif
	}
	else if (h->value.len == 0) {
		// An empty value is no list at all, so the value replaces it rather
		// than following an empty part.
		h->value = value;
	}
	else {
		data = ngx_pnalloc(r->pool, h->value.len + 1 + value.len);
		if (data == NULL) {
			return report_insufficient_memory_status(r->connection->log);
		}
		end = ngx_cpymem(data, h->value.data, h->value.len);
		*end++ = ',';
		ngx_memcpy(end, value.data, value.len);
		h->value.data = data;
		h->value.len += 1 + value.len;
	}
	return NGX_OK;
}

/**
 * Header filter for response message. This is called first in the header
 * filter change. It then call subsequent filter in the chain with the updated
 * response.
 * @param r the response.
 * @return the status code.
 */
static ngx_int_t
ngx_http_51D_header_filter(ngx_http_request_t *r) {
	ngx_http_51D_loc_conf_t *fdlcf;
	ngx_http_51D_srv_conf_t *fdscf;
	ngx_http_51D_main_conf_t *fdmcf;
	ngx_http_51D_match_conf_t *lMatchConf, *sMatchConf, *mMatchConf;
	ngx_http_51D_ctx_t *ctx;
	ngx_str_t *userAgent;
	const char *value;
	ngx_str_t values;
	size_t contentLength = 0;
#if nginx_version >= 1023000
	ngx_table_elt_t *cacheControl;
#else
	ngx_table_elt_t **cacheControls;
	ngx_uint_t i;
#endif

	if (ngx_http_51D_shm_resource_manager == NULL ||
		r->headers_in.headers.last == NULL) {
		return ngx_http_next_header_filter(r);
	}

	// Get 51Degrees configs.
	fdlcf = ngx_http_get_module_loc_conf(r, ngx_http_51D_module);
	fdscf = ngx_http_get_module_srv_conf(r, ngx_http_51D_module);
	fdmcf = ngx_http_get_module_main_conf(r, ngx_http_51D_module);

	lMatchConf = &fdlcf->matchConf;
	sMatchConf = &fdscf->matchConf;
	mMatchConf = &fdmcf->matchConf;

	// Determine if Set Headers should be set.
	// Always prioritise the lower level, so the order is
	// location, server, main.
	ngx_uint_t setHeaders = 0;
	if (lMatchConf->setHeaders == NGX_CONF_UNSET_UINT) {
		if (sMatchConf->setHeaders == NGX_CONF_UNSET_UINT) {
			setHeaders = mMatchConf->setHeaders != NGX_CONF_UNSET_UINT ?
				mMatchConf->setHeaders : 0;
		}
		else {
			setHeaders = sMatchConf->setHeaders;
		}
	}
	else {
		setHeaders = lMatchConf->setHeaders;
	}


	// Setting the headers. Other requests on this worker can have been matched
	// since this request's match directives were, so the headers have a match
	// of their own.
	if (setHeaders && fdmcf->setRespHeader != NULL) {
		ngx_http_51D_data_to_set *currentHeader = fdmcf->setRespHeader;
		if (ngx_http_51D_get_match(
			fdmcf, r, currentHeader->multi, NULL) != NGX_OK) {
			return NGX_ERROR;
		}
		for (; currentHeader != NULL; currentHeader = currentHeader->next) {
			if (addRespHeader(r, fdmcf, currentHeader) != NGX_OK) {
				return NGX_ERROR;
			}
		}
	}

	
	// Handling 51D_set_javascript_* directives
	if (lMatchConf->body != NULL) {

		userAgent = ((lMatchConf->body->multi & ngx_http_51D_multi_mode_mask_ua_only) &&
			(int)lMatchConf->body->variableName.len <= 0) ||
			(lMatchConf->body->multi & ngx_http_51D_multi_mode_mask_non_ua_only) ?
			ngx_http_51D_get_user_agent(r, NULL) :
			ngx_http_51D_get_user_agent(r, lMatchConf->body);

		memset(fdmcf->valueString, 0, FIFTYONE_DEGREES_MAX_STRING);
		values.data = (u_char *)fdmcf->valueString;
		values.len = FIFTYONE_DEGREES_MAX_STRING;

		if (lMatchConf->body->propertyCount > 0) {
			// Get a match. If there are multiple instances of
			// 51D_match_single, 51D_match_ua, 51D_match_ua_client_hints or 51D_match_all, then don't get the
			// match if it has already been fetched.
			// If Response Headers was performed and
			// a '51D_get_javascript_all' is used then
			// no need to perform detection again.
			if ((lMatchConf->body->multi & ngx_http_51D_multi_mode_mask_ua_only) ||
				((lMatchConf->body->multi & ngx_http_51D_multi_mode_mask_non_ua_only) && 
					(setHeaders == 0 || fdmcf->setRespHeaderCount <= 0))) {
				ngx_uint_t ngxCode = ngx_http_51D_get_match(fdmcf, r, lMatchConf->body->multi, userAgent);
				if (ngxCode != NGX_OK) {
					return ngxCode;
				}
			}

			// For each property, set the value in value_string_array.
			if (append_value(
				fdmcf,
				r,
				&values,
				(const char *)lMatchConf->body->property[0]->data) != NGX_OK) {
				return NGX_ERROR;
			}
		}

		// The body is a copy of this request's value in the request's pool,
		// so the value cannot change after the header is sent.
		value = (const char *)values.data;
		contentLength = ngx_strlen(value);
		if (contentLength == 0 ||
			ngx_strcmp(value, FIFTYONE_DEGREES_PROPERTY_NOT_AVAILABLE) == 0) {
			value = FIFTYONE_DEGREES_JAVASCRIPT_NOT_AVAILABLE;
			contentLength = ngx_strlen(value);
		}
		ctx = get_ctx(r);
		if (ctx == NULL) {
			return NGX_ERROR;
		}
		ctx->body.data = ngx_pnalloc(r->pool, contentLength);
		if (ctx->body.data == NULL) {
			return NGX_ERROR;
		}
		ngx_memcpy(ctx->body.data, value, contentLength);
		ctx->body.len = contentLength;
		ctx->hasBody = 1;

		// Send header. What the content handler or an upstream said about
		// its body (status line, length, encoding, range, validators, how
		// long it may be cached) is for a body that is not sent, and the
		// value is sent whole. The location's own configuration sets how
		// long the value may be cached. A replaced answer other than 200,
		// from NGINX or an upstream (a 404 where the script path has no
		// file, a 412, a 304 with no body), has a Content-Type for its own
		// body or none, so the value takes the location's. A 200 keeps its
		// Content-Type.
		if (r->headers_out.status != NGX_HTTP_OK) {
			r->headers_out.content_type.len = 0;
			r->headers_out.content_type.data = NULL;
			r->headers_out.content_type_len = 0;
			r->headers_out.content_type_lowcase = NULL;
			r->headers_out.content_type_hash = 0;
			r->headers_out.charset.len = 0;
			if (ngx_http_set_content_type(r) != NGX_OK) {
				return NGX_ERROR;
			}
		}
		r->headers_out.status = NGX_HTTP_OK;
		ngx_str_null(&r->headers_out.status_line);
		ngx_http_clear_content_length(r);
		r->headers_out.content_length_n = contentLength;
		if (r->headers_out.content_encoding != NULL) {
			r->headers_out.content_encoding->hash = 0;
			r->headers_out.content_encoding = NULL;
		}
		if (r->headers_out.content_range != NULL) {
			r->headers_out.content_range->hash = 0;
			r->headers_out.content_range = NULL;
		}
		ngx_http_clear_accept_ranges(r);
		ngx_http_clear_last_modified(r);
		ngx_http_clear_etag(r);
		if (r->headers_out.expires != NULL) {
			r->headers_out.expires->hash = 0;
			r->headers_out.expires = NULL;
		}
#if nginx_version >= 1023000
		for (cacheControl = r->headers_out.cache_control;
			cacheControl != NULL;
			cacheControl = cacheControl->next) {
			cacheControl->hash = 0;
		}
		r->headers_out.cache_control = NULL;
#else
		cacheControls = r->headers_out.cache_control.elts;
		for (i = 0; i < r->headers_out.cache_control.nelts; i++) {
			cacheControls[i]->hash = 0;
		}
		r->headers_out.cache_control.nelts = 0;
		// expires reuses the array's first item when the array exists, and
		// that item is now hidden, so it starts a new array instead.
		r->headers_out.cache_control.elts = NULL;
#endif
		r->allow_ranges = 0;
		// The value has no validators, so a conditional request is not
		// checked against it and the value is always sent.
		r->disable_not_modified = 1;
	}
	return ngx_http_next_header_filter(r);
}

/**
 * Body filter of the response. This is called first in the body filter chain.
 * It then call the subsequent filter in the chain with the updated response
 * and either old or new content, depending on whether a matching is
 * successfully performed.
 * @param r the response.
 * @param in the body chain.
 * @return the status code.
 */
static ngx_int_t
ngx_http_51D_body_filter(ngx_http_request_t *r, ngx_chain_t *in) {
	ngx_buf_t *b;
	ngx_chain_t out, *cl;
	ngx_http_51D_ctx_t *ctx;

	ctx = ngx_http_get_module_ctx(r, ngx_http_51D_module);
	if (ctx == NULL || ctx->hasBody == 0) {
		return ngx_http_next_body_filter(r, in);
	}

	// The body the content handler or an upstream gives is not sent, so
	// each of its buffers is marked as consumed.
	for (cl = in; cl != NULL; cl = cl->next) {
		cl->buf->pos = cl->buf->last;
		cl->buf->file_pos = cl->buf->file_last;
	}

	if (ctx->sent) {
		return ngx_http_next_body_filter(r, NULL);
	}
	ctx->sent = 1;

	b = ngx_calloc_buf(r->pool);
	if (b == NULL) {
		return NGX_ERROR;
	}
	b->last_buf = (r == r->main) ? 1 : 0;
	b->last_in_chain = 1;
	b->memory = 1;
	b->pos = ctx->body.data;
	b->last = ctx->body.data + ctx->body.len;

	out.buf = b;
	out.next = NULL;

	return ngx_http_next_body_filter(r, &out);
}

/**
 * Set data function. Initialises the data structure for a given occurrence
 * of "51D_match_single", "51D_match_ua", "51D_match_ua_client_hints", "51D_match_all", "51D_get_javascript_single" or
 * "51D_get_javascript_all" in the config file. Allocates space required and
 * sets the name and properties.
 *
 * @param cf the nginx config.
 * @param data data to be set.
 * @param value the values passed from the config file.
 * @param propertiesString command separated list of properties.
 * @param propertiesCount number of properties in the string.
 * @param fdmcf 51Degrees main config.
 * @return Nginx status code.
 */
static char *
set_data(
	ngx_conf_t *cf,
	ngx_http_51D_data_to_set *data,
	ngx_str_t *value,
	char *propertiesString,
	int propertiesCount,
	ngx_http_51D_main_conf_t *fdmcf)
{
	char *tok, *saveptr = NULL;
	const char *tokPos = NULL;

	// Allocate space for the properties array.
	data->property =
		(ngx_str_t **)ngx_palloc(cf->pool, sizeof(ngx_str_t *)*propertiesCount);
	if (data->property == NULL) {
		report_insufficient_memory_status(cf->log);
		return NGX_CONF_ERROR;	
	}

	tok = strtok_r((char *)propertiesString, (const char *)",", &saveptr);
	while (tok != NULL) {
		data->property[data->propertyCount] =
			(ngx_str_t *)ngx_palloc(cf->pool, sizeof(ngx_str_t));
		if (data->property[data->propertyCount] == NULL) {
			report_insufficient_memory_status(cf->log);
			return NGX_CONF_ERROR;
		}

		data->property[data->propertyCount]->data =
			(u_char *)ngx_palloc(cf->pool, sizeof(u_char) * ((ngx_strlen(tok) + 1)));
		if (data->property[data->propertyCount]->data == NULL) {
			report_insufficient_memory_status(cf->log);
			return NGX_CONF_ERROR;
		}

		data->property[data->propertyCount]->len = ngx_strlen(tok);
		ngx_memcpy(
			data->property[data->propertyCount]->data,
			(u_char *)tok,
			data->property[data->propertyCount]->len + 1);

		// The AgentSignature properties come from the request's headers, so
		// they are not among those the data set is initialised with.
		bool signatureProperty =
			fiftyoneDegreesWebBotAuthGetPropertyFromName(tok) !=
				FIFTYONE_DEGREES_WEB_BOT_AUTH_PROPERTY_UNKNOWN;
		if (signatureProperty || StringCompare(
				tok, FIFTYONE_DEGREES_WEB_BOT_AUTH_PROPERTY) == 0) {
			fdmcf->signatureNamed = 1;
		}
		else if (!is_metadata(tok)) {
			fdmcf->dataPropertyNamed = 1;
		}

		// A is not already included if it does not present
		// in the composed properties string and is not a substring
		// of other already presented properties.
		// e.g. ScreenPixelsWidth is substring of ScreenPixelsWidthJavascript
		// so when checking the present of ScreenPixelsWidth, need to
		// make sure that it is not mistaken with substring of
		// ScreenPixelsWidthJavascript.
		tokPos = ngx_strstr(fdmcf->properties, tok);
		if ((tokPos == NULL ||
			(tokPos != NULL &&
				(tokPos + ngx_strlen(tok))[0] != ',' &&
				(tokPos + ngx_strlen(tok))[0] != '\0')) &&
			 !is_metadata(tok) && !signatureProperty) {
			add_value(
				",",
				tok,
				fdmcf->properties,
				FIFTYONE_DEGREES_MAX_PROPS_STRING - strlen(fdmcf->properties));
		}
		data->propertyCount++;
		tok = strtok_r(NULL, ",", &saveptr);
	}

	// Multi header matches use the decoded GetHighEntropyValues evidence
	// where the data file supports it, so the property which carries that
	// evidence must be initialised with the data set even though it is
	// not named in a directive. See get_properties_hash.
	if ((data->multi & ngx_http_51D_multi_mode_mask_non_ua_only) != 0) {
		tok = "JavascriptGetHighEntropyValues";
		tokPos = ngx_strstr(fdmcf->properties, tok);
		if (tokPos == NULL ||
			((tokPos + ngx_strlen(tok))[0] != ',' &&
				(tokPos + ngx_strlen(tok))[0] != '\0')) {
			add_value(
				",",
				tok,
				fdmcf->properties,
				FIFTYONE_DEGREES_MAX_PROPS_STRING - strlen(fdmcf->properties));
		}
	}

	// Set the variable name or other header if they are specified.
	// If data is for response body, there will be no header.
	// For 51D_match_single, 51D_match_ua, 51D_match_ua_client_hints and 51D_match_all, 
	// number of arguments is from 2 to 3, while
	// for 51D_get_javascript_single and 51D_get_javascript_all
	// it is 1 to 2.
	if ((data->headerName.len == 0 && (int)cf->args->nelts >= 3) ||
		(data->headerName.len > 0 && (int)cf->args->nelts >= 4)) {
		// Body data will only take 2 arguments while header data
		// takes 3
		ngx_uint_t i = data->headerName.len > 0 ? 3 : 2;
		if (value[i].data[0] == '$') {
			data->variableName.data = value[i].data + 1;
			data->variableName.len = value[i].len - 1;
		}
		else {
			ngx_log_error(
				NGX_LOG_ERR,
				cf->cycle->log,
				0,
				"51Degrees argument '%s' is not in a valid format",
				(const char *)value[i].data);
			return NGX_CONF_ERROR;
		}
	}
	else {
		data->variableName = (ngx_str_t)ngx_null_string;
	}
	return NGX_CONF_OK;
}

/**
 * Set up the header to be set.
 * @param cf the nginx config.
 * @param header the header to be set.
 * @param value the value that is passed from the config file.
 * @param fdmcf the 51Degrees main config.
 * @return the status code.
 */
static char*
ngx_http_51D_set_header(
	ngx_conf_t *cf,
	ngx_http_51D_data_to_set *header,
	ngx_str_t *value,
	ngx_http_51D_main_conf_t *fdmcf)
{
	int propertiesCount, charPos;
	char *propertiesString;

	// Initialise the property count.
	header->propertyCount = 0;

	// Set the name of the header.
	header->headerName.data = (u_char *)ngx_palloc(cf->pool, value[1].len + 1);
	header->lowerHeaderName.data = (u_char *)ngx_palloc(cf->pool, value[1].len + 1);
	if (header->headerName.data == NULL ||
		header->lowerHeaderName.data == NULL) {
		report_insufficient_memory_status(cf->log);
		return NGX_CONF_ERROR;
	}
	ngx_memcpy(header->headerName.data, value[1].data, value[1].len + 1);
	header->headerName.len = value[1].len;
	ngx_strlow(header->lowerHeaderName.data, header->headerName.data, header->headerName.len);
	header->lowerHeaderName.len = header->headerName.len;

	// Set the properties string to the second argument in the config file.
	propertiesString = (char *)value[2].data;

	// Count the properties in the string.
	propertiesCount = 1;
	for (charPos = 0; charPos < (int)value[2].len; charPos++) {
		if (propertiesString[charPos] == ',') {
			propertiesCount++;
		}
	}
	return set_data(cf, header, value, propertiesString, propertiesCount, fdmcf);
}

/**
 * Set up the body to be set.
 * @param cf the nginx config.
 * @param body to be set.
 * @param value the value that is passed from the config file.
 * @param fdmcf the 51Degrees main config.
 * @return the status code
 */
static char*
ngx_http_51D_set_body(
	ngx_conf_t *cf,
	ngx_http_51D_data_to_set *body,
	ngx_str_t *value,
	ngx_http_51D_main_conf_t *fdmcf)
{
	int propertiesCount, charPos;
	char *propertiesString;

	// Initialise the property count.
	body->propertyCount = 0;

	// Default the header name to NULL and 0 length for body data.
	body->headerName.data = NULL;
	body->lowerHeaderName.data = NULL;
	body->headerName.len = 0;
	body->lowerHeaderName.len = 0;

	// Set the properties string to the second argument in the config file.
	propertiesString = (char *)value[1].data;

	// Count the properties in the string.
	propertiesCount = 1;
	for (charPos = 0; charPos < (int)value[1].len; charPos++) {
		if (propertiesString[charPos] == ',') {
			propertiesCount++;
		}
	}

	if (propertiesCount > 1) {
		ngx_log_error(
			NGX_LOG_ERR,
			cf->log,
			0,
			"51Degrees only one property can be used to get Javascript.");
		return NGX_CONF_ERROR;
	}

	// The value of these is free text, which is not a script.
	switch (fiftyoneDegreesWebBotAuthGetPropertyFromName(propertiesString)) {
	case FIFTYONE_DEGREES_WEB_BOT_AUTH_PROPERTY_AGENT:
	case FIFTYONE_DEGREES_WEB_BOT_AUTH_PROPERTY_KEY_ID:
	case FIFTYONE_DEGREES_WEB_BOT_AUTH_PROPERTY_ALGORITHM:
	case FIFTYONE_DEGREES_WEB_BOT_AUTH_PROPERTY_NONCE:
		ngx_conf_log_error(
			NGX_LOG_EMERG,
			cf,
			0,
			"\"%V\" directive does not take \"%V\", because its value is "
			"free text",
			&value[0],
			&value[1]);
		return NGX_CONF_ERROR;
	default:
		break;
	}

	return set_data(cf, body, value, propertiesString, propertiesCount, fdmcf);
}

/**
 * Add the name of a header that a directive sets to those of the server block
 * the directive is in. Directives that set the same header share one name, so
 * a header the module has set is known by where its name is.
 * @param cf the nginx config.
 * @param name of the header in lower case, which is moved to the shared one.
 * @return NGX_OK, or NGX_ERROR where memory could not be allocated, which is
 * logged.
 */
static ngx_int_t
add_header_name(ngx_conf_t *cf, ngx_str_t *name)
{
	ngx_http_51D_srv_conf_t *fdscf =
		ngx_http_conf_get_module_srv_conf(cf, ngx_http_51D_module);
	ngx_str_t *names;
	ngx_uint_t i;

	if (fdscf->headerNames == NULL) {
		fdscf->headerNames = ngx_array_create(cf->pool, 4, sizeof(ngx_str_t));
		if (fdscf->headerNames == NULL) {
			return report_insufficient_memory_status(cf->log);
		}
	}

	names = fdscf->headerNames->elts;
	for (i = 0; i < fdscf->headerNames->nelts; i++) {
		if (names[i].len == name->len &&
			ngx_memcmp(names[i].data, name->data, name->len) == 0) {
			*name = names[i];
			return NGX_OK;
		}
	}

	names = ngx_array_push(fdscf->headerNames);
	if (names == NULL) {
		return report_insufficient_memory_status(cf->log);
	}
	*names = *name;
	return NGX_OK;
}

/**
 * Set function. Is called for each occurrence of "51D_match_single", "51D_match_ua", "51D_match_ua_client_hints" or
 * "51D_match_all". Allocates space for the header structure and initialises
 * it with the set header function.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param matchConf the match config.
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_conf_header(
ngx_conf_t *cf, ngx_command_t *cmd, ngx_http_51D_match_conf_t *matchConf)
{
	ngx_http_51D_main_conf_t *fdmcf;
	ngx_http_51D_data_to_set *header;
	ngx_str_t *value;
	char *status;

	// Get the arguments from the config.
	value = cf->args->elts;

	// Get the modules location and main config.
	fdmcf = ngx_http_conf_get_module_main_conf(cf, ngx_http_51D_module);

	// Get the end of the header list.
	if (matchConf->header == NULL)
	{
		// Allocate the space for the first header in the current location config.
		matchConf->header =
			(ngx_http_51D_data_to_set*)ngx_palloc(
				cf->pool, sizeof(ngx_http_51D_data_to_set));
		if (matchConf->header == NULL) {
			report_insufficient_memory_status(cf->log);
			return NGX_CONF_ERROR;
		}

		header = matchConf->header;
	}
	else {
		header = matchConf->header;
		while (header->next != NULL)
		{
			header = header->next;
		}
		// Allocate the space for the next header in the current location config.
		header->next =
			(ngx_http_51D_data_to_set*)ngx_palloc(
				cf->pool, sizeof(ngx_http_51D_data_to_set));
		if (header->next == NULL) {
			report_insufficient_memory_status(cf->log);
			return NGX_CONF_ERROR;
		}

		header = header->next;
	}

	// Set the next pointer to NULL to show it is the last in the list.
	header->next = NULL;

	// Enable Sec-CH-UA-* HTTP header matching.
	if (ngx_strcmp(cmd->name.data, "51D_match_ua_client_hints") == 0) {
		header->multi = ngx_http_51D_multi_mode_mask_client_hints;
		matchConf->multiMask = ngx_http_51D_multi_mode_mask_client_hints;
	}
	// Enable single User-Agent matching.
	else if (ngx_strcmp(cmd->name.data, "51D_match_single") == 0
		|| ngx_strcmp(cmd->name.data, "51D_match_ua") == 0) {
		header->multi = ngx_http_51D_multi_mode_mask_ua_only;
		matchConf->multiMask = ngx_http_51D_multi_mode_mask_ua_only;
	}
	// Enable multiple HTTP header matching.
	else if (ngx_strcmp(cmd->name.data, "51D_match_all") == 0) {
		header->multi = ngx_http_51D_multi_mode_mask_all_evidence;
		matchConf->multiMask = ngx_http_51D_multi_mode_mask_all_evidence;
	}


	// Set the properties for the selected location.
	status = ngx_http_51D_set_header(cf, header, value, fdmcf);
	if (status != NGX_OK) {
		return status;
	}
	if (add_header_name(cf, &header->lowerHeaderName) != NGX_OK) {
		return NGX_CONF_ERROR;
	}

	matchConf->headerCount++;

	return NGX_CONF_OK;
}

/**
 * Set function. Is called for each occurrence of "51D_get_javascript_single" or
 * "51D_get_javascript_all". Allocates space for the body structure and
 * initialises it with the set body function.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param matchConf the match config.
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_conf_body(
ngx_conf_t *cf, ngx_command_t *cmd, ngx_http_51D_match_conf_t *matchConf)
{
	ngx_http_51D_main_conf_t *fdmcf;
	ngx_http_51D_data_to_set *body;
	ngx_str_t *value;
	char *status;

	// Get the arguments from the config.
	value = cf->args->elts;

	// Get the modules location and main config.
	fdmcf = ngx_http_conf_get_module_main_conf(cf, ngx_http_51D_module);

	// Get the body.
	if (matchConf->body == NULL)
	{
		// Allocate the space for the body in the current location config.
		matchConf->body =
			(ngx_http_51D_data_to_set*)ngx_palloc(
				cf->pool, sizeof(ngx_http_51D_data_to_set));
		if (matchConf->body == NULL) {
			report_insufficient_memory_status(cf->log);
			return NGX_CONF_ERROR;
		}

		body = matchConf->body;
	}
	else {
		ngx_log_error(
			NGX_LOG_ERR,
			cf->log,
			0,
			"51Degrees there can only be one body to set.");
		return NGX_CONF_ERROR;
	}

	// Set the next pointer to NULL to show there is only one body.
	body->next = NULL;

	// Enable single User-Agent matching.
	if (ngx_strcmp(cmd->name.data, "51D_get_javascript_single") == 0) {
		body->multi = ngx_http_51D_multi_mode_mask_ua_only;
		matchConf->multiMask = ngx_http_51D_multi_mode_mask_ua_only;
	}
	// Enable multiple HTTP header matching.
	else if (ngx_strcmp(cmd->name.data, "51D_get_javascript_all") == 0) {
		body->multi = ngx_http_51D_multi_mode_mask_all_evidence;
		matchConf->multiMask = ngx_http_51D_multi_mode_mask_all_evidence;
	}

	// Set the properties for the selected location.
	status = ngx_http_51D_set_body(cf, body, value, fdmcf);
	if (status != NGX_OK) {
		return status;
	}

	return NGX_CONF_OK;
}

/**
 * Set function. Is called for each occurrence of "51D_set_resp_headers"
 * Allocates space for the body structure and initialises it with the
 * set body function.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param matchConf the match config.
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_conf_resp(
ngx_conf_t *cf, ngx_command_t *cmd, ngx_http_51D_match_conf_t *matchConf)
{
	ngx_str_t *value;

	// Get the arguments from the config.
	value = cf->args->elts;

	if (value->len > 0 && ngx_strcmp("on", value[1].data) == 0) {
		matchConf->setHeaders = 1;
		// The SetHeader properties are discovered from the data file, so
		// all of its properties must be initialised. See
		// get_properties_hash.
		ngx_http_51D_main_conf_t *fdmcf =
			ngx_http_conf_get_module_main_conf(cf, ngx_http_51D_module);
		fdmcf->respHeadersEnabled = 1;
	}
	else if (value->len > 0 && ngx_strcmp("off", value[1].data) == 0) {
		matchConf->setHeaders = 0;
	}
	else {
		ngx_log_error(
			NGX_LOG_WARN,
			cf->log,
			0,
			"51Degrees incorrect input format value for 51D_set_resp_headers directive. "
			"Value can only be 'on' or 'off'.");
		return NGX_CONF_ERROR;
	}

	return NGX_CONF_OK;
}

/**
 * Set function. Is called for occurrences of "51D_set_resp_headers"
 * in a location config block.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param conf A pointer to the context for configuration object
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_loc_resp(ngx_conf_t* cf, ngx_command_t *cmd, void *conf)
{
	ngx_http_51D_loc_conf_t *fdlcf =
		ngx_http_conf_get_module_loc_conf(cf, ngx_http_51D_module);
	return ngx_http_51D_set_conf_resp(cf, cmd, &fdlcf->matchConf);
}

/**
 * Set function. Is called for occurrences of "51D_set_resp_headers" 
 * in a server config block.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param conf A pointer to the context for configuration object
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_srv_resp(ngx_conf_t* cf, ngx_command_t *cmd, void *conf)
{
	ngx_http_51D_srv_conf_t *fdscf =
		ngx_http_conf_get_module_srv_conf(cf, ngx_http_51D_module);
	return ngx_http_51D_set_conf_resp(cf, cmd, &fdscf->matchConf);
}

/**
 * Set function. Is called for occurrences of "51D_set_resp_headers" 
 * in a main config block. 
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param conf A pointer to the context for configuration object
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_main_resp(ngx_conf_t* cf, ngx_command_t *cmd, void *conf)
{
	ngx_http_51D_main_conf_t *fdmcf =
		ngx_http_conf_get_module_main_conf(cf, ngx_http_51D_module);
	return ngx_http_51D_set_conf_resp(cf, cmd, &fdmcf->matchConf);
}

/**
 * Set function. Is called for occurrences of "51D_get_javascript_single" or
 * "51D_javascript_all" in a location config block. Allocates space for the
 * body structure and initialises it with the set body function.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param conf A pointer to the context for configuration object
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_loc_cdn(ngx_conf_t* cf, ngx_command_t *cmd, void *conf)
{
	ngx_http_51D_loc_conf_t *fdlcf =
		ngx_http_conf_get_module_loc_conf(cf, ngx_http_51D_module);
	return ngx_http_51D_set_conf_body(cf, cmd, &fdlcf->matchConf);
}

/**
 * Set function. Is called for occurrences of "51D_match_single", "51D_match_ua", "51D_match_ua_client_hints" or
 * "51D_match_all" in a location config block. Allocates space for the
 * header structure and initialises it with the set header function.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param conf A pointer to the context for configuration object
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_loc(ngx_conf_t* cf, ngx_command_t *cmd, void *conf)
{
	ngx_http_51D_loc_conf_t *fdlcf =
		ngx_http_conf_get_module_loc_conf(cf, ngx_http_51D_module);
	return ngx_http_51D_set_conf_header(cf, cmd, &fdlcf->matchConf);
}

/**
 * Set function. Is called for occurrences of "51D_match_single", "51D_match_ua", "51D_match_ua_client_hints" or
 * "51D_match_all" in a server config block. Allocates space for the
 * header structure and initialises it with the set header function.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param conf A pointer to the context for configuration object
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_srv(ngx_conf_t* cf, ngx_command_t *cmd, void *conf)
{
	ngx_http_51D_srv_conf_t *fdscf =
		ngx_http_conf_get_module_srv_conf(cf, ngx_http_51D_module);
	return ngx_http_51D_set_conf_header(cf, cmd, &fdscf->matchConf);
}

/**
 * Set function. Is called for occurrences of "51D_match_single", "51D_match_ua", "51D_match_ua_client_hints" or
 * "51D_match_all" in a http config block. Allocates space for the
 * header structure and initialises it with the set header function.
 * @param cf the nginx conf.
 * @param cmd the name of the command called from the config file.
 * @param conf A pointer to the context for configuration object
 * @return char* nginx conf status.
 */
static char *ngx_http_51D_set_main(ngx_conf_t* cf, ngx_command_t *cmd, void *conf)
{
	ngx_http_51D_main_conf_t *fdmcf =
		ngx_http_conf_get_module_main_conf(cf, ngx_http_51D_module);
	return ngx_http_51D_set_conf_header(cf, cmd, &fdmcf->matchConf);
}

/**
 * @}
 */
